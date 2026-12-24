import AuthenticationServices
import ClerkKit
import ClerkKitUI
import CryptoKit
import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Zine's first signed-out screen. One screen for new and returning people: Apple, Google and email
/// each sign in or create the account as needed. Someone who arrived from a zine link sees that
/// zine as the hero (who sent it, its title, what is in it); anyone else sees a wall of artwork.
struct ZineAuthEntryView: View {
    private enum AuthRoute: Identifiable {
        case email
        case socialContinuation

        var id: String {
            switch self {
            case .email: "email"
            case .socialContinuation: "social-continuation"
            }
        }
    }

    /// The new API, read without signing in for a zine link's preview.
    var nextAPIBaseURL: URL?
    /// A zine link tapped before signing in.
    var zineCode: String?

    @Environment(Clerk.self) private var clerk

    @State private var zine: NextFirstRunZine?
    @State private var authRoute: AuthRoute?
    @State private var isAuthenticating = false
    @State private var errorMessage: String?

    var body: some View {
        FirstRunSignInLayout(zine: zine, arrivedFromZine: zineCode != nil, legalLinks: legalLinks) {
            authenticationChoices
        }
        .task(id: zineCode) { await loadPreview() }
        .fullScreenCover(item: $authRoute) { route in
            switch route {
            case .email:
                ZineEmailAuthFlowView(zine: zineCode == nil ? nil : zine ?? NextFirstRunZine(pictures: []))
            case .socialContinuation:
                AuthView(mode: .signInOrUp)
                    .tint(Ember.accent)
            }
        }
        .alert("Couldn’t continue", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { ActionRowHaptics.play(); errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
        .firstRunDark()
    }

    private var authenticationChoices: some View {
        VStack(spacing: 10) {
            if providerIsAvailable(.apple) {
                SignInWithAppleButton(.continue) { request in
                    SourcesOnboardingProgress.recordAuthAttempt()
                    request.requestedScopes = [.email, .fullName]
                    request.nonce = appleRequestNonce()
                } onCompletion: { result in
                    handleAppleAuthorization(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 54)
                .overlay {
                    // Apple's button underneath takes the tap; this is how it looks.
                    FirstRunAppleLabel()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .clipShape(.capsule)
                .disabled(isAuthenticating || clerk.environment == nil)
            }

            HStack(spacing: 10) {
                if providerIsAvailable(.google) {
                    Button {
                        ActionRowHaptics.play()
                        Task { await authenticateWithGoogle() }
                    } label: {
                        HStack(spacing: 10) {
                            Image("GoogleG").resizable().scaledToFit().frame(width: 18, height: 18)
                            Text("Google")
                        }
                    }
                    .buttonStyle(FirstRunPillStyle(kind: .secondary))
                    .disabled(isAuthenticating || clerk.environment == nil)
                    .accessibilityLabel("Continue with Google")
                }
                Button {
                    ActionRowHaptics.play()
                    authRoute = .email
                } label: {
                    Label("Email", systemImage: "envelope")
                }
                .buttonStyle(FirstRunPillStyle(kind: .secondary))
                .disabled(clerk.environment == nil)
                .accessibilityLabel("Continue with email")
                .accessibilityIdentifier("auth-email")
            }

            if isAuthenticating {
                ProgressView().tint(Ember.ink).padding(.top, 4)
            }
        }
    }

    private var legalLinks: (terms: URL?, privacy: URL?) {
        (clerk.environment?.displayConfig.termsUrl.flatMap(URL.init(string:)),
         clerk.environment?.displayConfig.privacyPolicyUrl.flatMap(URL.init(string:)))
    }

    private func loadPreview() async {
        guard let zineCode, let nextAPIBaseURL else {
            zine = nil
            return
        }
        // `GET /v1/shared/zines/{code}` is public: it needs no token.
        let client = NextAPIClient(baseURL: nextAPIBaseURL, tokenProvider: { "" })
        if let preview = try? await client.zineLinkPreview(code: zineCode) {
            zine = NextFirstRunZine(shared: preview)
        }
    }

    private func providerIsAvailable(_ provider: OAuthProvider) -> Bool {
        guard let environment = clerk.environment else { return true }
        return environment.userSettings.social.values.contains {
            $0.strategy == provider.strategy && $0.enabled && $0.authenticatable
        }
    }

    private func authenticateWithGoogle() async {
        guard !isAuthenticating else { return }
        SourcesOnboardingProgress.recordAuthAttempt()
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            // Transferable: a new Google account becomes a sign-up, an existing one signs in.
            continueIfNeeded(try await clerk.auth.signInWithOAuth(provider: .google))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleAppleAuthorization(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                errorMessage = "Apple didn’t return an identity token. Please try again."
                return
            }
            isAuthenticating = true
            Task {
                defer { isAuthenticating = false }
                do {
                    let canCreateAccount = clerk.environment?.userSettings.signUp.mode == "public"
                    let result = if canCreateAccount {
                        try await clerk.auth.signUpWithIdToken(
                            token,
                            provider: .apple,
                            firstName: credential.fullName?.givenName,
                            lastName: credential.fullName?.familyName
                        )
                    } else {
                        try await clerk.auth.signInWithIdToken(
                            token,
                            provider: .apple,
                            transferable: false
                        )
                    }
                    continueIfNeeded(result)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        case .failure(let error):
            if let authorizationError = error as? ASAuthorizationError {
                guard authorizationError.code != .canceled else { return }
                errorMessage = "Apple sign-in isn’t available on this device. Check your Apple Account in Settings and try again."
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func appleRequestNonce() -> String {
        let randomBytes = Data((0 ..< 32).map { _ in UInt8.random(in: .min ... .max) })
        return Data(SHA256.hash(data: randomBytes))
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func continueIfNeeded(_ result: TransferFlowResult) {
        let isComplete: Bool
        switch result {
        case .signIn(let signIn): isComplete = signIn.status == .complete
        case .signUp(let signUp): isComplete = signUp.status == .complete
        }
        if !isComplete {
            authRoute = .socialContinuation
        }
    }
}

/// "Continue with Apple" as the first run draws it: a light pill.
struct FirstRunAppleLabel: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo").font(.system(size: 19))
            Text("Continue with Apple")
        }
        .font(.system(size: 17, weight: .semibold))
        .tracking(-0.2)
        .foregroundStyle(Ember.canvas)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ember.ink)
    }
}

/// The sign-in screen's layout, apart from Clerk so screenshots can draw it: the hero, the words,
/// then the buttons and the terms at the bottom.
struct FirstRunSignInLayout<Buttons: View>: View {
    let zine: NextFirstRunZine?
    let arrivedFromZine: Bool
    var legalLinks: (terms: URL?, privacy: URL?) = (nil, nil)
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Ember.canvas.ignoresSafeArea()
                if let fold = FirstRunFold.vertical(proxy) {
                    folded(proxy, fold)
                } else {
                    stacked(proxy)
                }
            }
        }
        .accessibilityIdentifier("auth-entry")
    }

    private func glow(center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(
            colors: [Ember.accent.opacity(0.24), Ember.accent.opacity(0.08), .clear],
            center: center, startRadius: 0, endRadius: radius)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// A phone, or a closed Duo: the hero on top, then the words, then the buttons.
    private func stacked(_ proxy: GeometryProxy) -> some View {
        let compact = proxy.size.height < 700
        let heroHeight = proxy.size.height * (compact ? 0.34 : 0.40)
        return ZStack(alignment: .top) {
            if arrivedFromZine {
                glow(center: UnitPoint(x: 0.5, y: compact ? 0.18 : 0.22), radius: proxy.size.width * 0.85)
            } else {
                FirstRunArtworkWall()
                    .frame(height: heroHeight + proxy.safeAreaInsets.top + 40)
                    .ignoresSafeArea(edges: [.top, .horizontal])
            }
            VStack(alignment: .leading, spacing: 0) {
                if arrivedFromZine {
                    FirstRunZineFan(pictures: zine?.pictures ?? [])
                        .frame(height: heroHeight)
                        .padding(.horizontal, -24)
                        .padding(.bottom, 16)
                } else {
                    Spacer().frame(height: heroHeight)
                }
                words(compact: compact)
                Spacer(minLength: 20)
                buttons()
                terms
                    .padding(.top, 16)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, compact ? 8 : 14)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .scrollsWhenShort(proxy)
        }
    }

    /// An opened Duo: the hero fills the left face, the words and buttons sit on the right, so
    /// the fold never runs through text or a button.
    private func folded(_ proxy: GeometryProxy, _ fold: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 0) {
            ZStack {
                if arrivedFromZine {
                    glow(center: .center, radius: fold.lowerBound * 0.9)
                    FirstRunZineFan(pictures: zine?.pictures ?? [])
                        .frame(height: min(proxy.size.height * 0.6, fold.lowerBound * 0.8))
                } else {
                    FirstRunArtworkWall()
                        .ignoresSafeArea()
                }
            }
            .frame(width: max(0, fold.lowerBound))
            .frame(maxHeight: .infinity)
            .clipped()
            Color.clear.frame(width: fold.upperBound - fold.lowerBound)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 24)
                words(compact: false)
                Spacer(minLength: 32)
                buttons()
                terms.padding(.top, 16)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 14)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .scrollsWhenShort(proxy)
        }
    }

    @ViewBuilder private func words(compact: Bool) -> some View {
        if arrivedFromZine {
            VStack(alignment: .leading, spacing: 0) {
                FirstRunSentLine(text: zine?.sentLine ?? "A friend sent you a zine")
                FirstRunHeadline(text: zine?.title ?? "Your zine is ready", size: compact ? 30 : 36)
                    .lineLimit(3)
                    .padding(.top, 14)
                if let meta = zine?.metaLine {
                    Text(meta)
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.muted)
                        .padding(.top, 10)
                }
                Text("Make an account to open it. It stays in your Library, and anything in it saves with one tap.")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, compact ? 12 : 18)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Image("ZineMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                    .background(.black)
                    .clipShape(.rect(cornerRadius: 11))
                    .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Ember.line, lineWidth: 1) }
                    .accessibilityHidden(true)
                FirstRunHeadline(text: "Everything you follow, in one place.", size: compact ? 32 : 36)
                    .padding(.top, 18)
                Text("Podcasts, videos and reading, a daily edition built from them, and zines to share the best with friends.")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
    }

    @ViewBuilder private var terms: some View {
        let text: Text = {
            guard let terms = legalLinks.terms, let privacy = legalLinks.privacy else {
                return Text("By continuing you agree to the Terms and Privacy Policy.")
            }
            return Text(.init("By continuing you agree to the [Terms](\(terms.absoluteString)) and [Privacy Policy](\(privacy.absoluteString))."))
        }()
        text
            .font(.system(size: 12))
            .foregroundStyle(Ember.muted)
            .tint(Ember.ink)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

private extension View {
    /// Fills the screen when everything fits, and scrolls when it doesn't (a landscape iPhone),
    /// so the sign-in buttons can always be reached.
    func scrollsWhenShort(_ proxy: GeometryProxy) -> some View {
        ScrollView {
            frame(minHeight: proxy.size.height, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }
}
