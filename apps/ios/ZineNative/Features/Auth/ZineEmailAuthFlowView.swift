import ClerkKit
import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Email authentication stays in Zine while Clerk handles identities and sessions. It starts by
/// asking for the address, then signs in, or creates the account when Clerk has no one with it.
struct ZineEmailAuthFlowView: View {
    enum Mode { case signIn, signUp }

    enum Step {
        case enterEmail, loading, password, createPassword, emailCode, resetCode, newPassword
        case secondFactor, secondFactorOptions, additionalDetails
    }

    @Environment(Clerk.self) private var clerk
    @Environment(\.dismiss) private var dismiss

    /// The zine someone arrived with, kept in view as a chip ("From Erik").
    let zine: NextFirstRunZine?

    @State private var mode: Mode = .signIn
    @State private var emailAddress: String
    @State private var step: Step
    @State private var signIn: SignIn?
    @State private var signUp: SignUp?
    @State private var password = ""
    @State private var confirmation = ""
    @State private var code: String
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var username = ""
    @State private var acceptedTerms = false
    @State private var secondFactorType: SignIn.MfaType?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case email, password, confirmation, code, firstName, lastName, username }

    /// `step`, `emailAddress` and `code` are for screenshots; the app starts at the address.
    init(zine: NextFirstRunZine?, step: Step = .enterEmail, emailAddress: String = "", code: String = "") {
        self.zine = zine
        _step = State(initialValue: step)
        _emailAddress = State(initialValue: emailAddress)
        _code = State(initialValue: code)
    }

    private var passwordIsEnabled: Bool {
        clerk.environment?.userSettings.attributes["password"]?.enabled == true
    }

    private var legalConsentIsEnabled: Bool {
        clerk.environment?.userSettings.signUp.legalConsentEnabled == true
    }

    private var isBackupCode: Bool {
        if case .backupCode? = secondFactorType { return true }
        return false
    }

    private var canResendSecondFactor: Bool {
        if case .emailCode? = secondFactorType { return true }
        if case .phoneCode? = secondFactorType { return true }
        return false
    }

    private var supportedSecondFactors: [Factor] {
        (signIn?.supportedSecondFactors ?? []).filter {
            [.emailCode, .phoneCode, .totp, .backupCode].contains($0.strategy)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            // On an opened Duo, one face (the fold never runs through a field).
            let region = FirstRunFold.readingRegion(proxy)
            form
                .frame(width: region.width)
                .offset(x: region.minX)
                .frame(width: proxy.size.width, alignment: .leading)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .firstRunDark()
        .task { await start() }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FirstRunHeadline(text: title, size: 32)
                    .padding(.bottom, 10)

                subtitleText
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 28)

                content

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.48, blue: 0.42))
                        .padding(.top, 18)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                FirstRunCircleButton(systemImage: "chevron.left", label: "Back") { goBack() }
                Spacer()
                if let zine { FirstRunZineChip(zine: zine) }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
        }
    }

    private var subtitleText: Text {
        switch step {
        case .emailCode, .resetCode:
            Text("We sent a 6-digit code to ") + Text(emailAddress).foregroundStyle(Ember.ink) + Text(".")
        default:
            Text(subtitle)
        }
    }

    private var title: String {
        switch step {
        case .enterEmail: return "What’s your email?"
        case .loading: return errorMessage == nil ? "One moment…" : "Check your email."
        case .password: return "Enter your password."
        case .createPassword: return "Create a password."
        case .emailCode: return "Check your email"
        case .resetCode: return "Reset your password."
        case .newPassword: return "Set a new password."
        case .secondFactor, .secondFactorOptions: return "One more step."
        case .additionalDetails: return "Finish your account."
        }
    }

    private var subtitle: String {
        switch step {
        case .enterEmail: return "We’ll sign you in, or make your account if you’re new."
        case .loading: return errorMessage == nil ? "Getting things ready for \(emailAddress)." : emailAddress
        case .password, .createPassword, .additionalDetails: return emailAddress
        case .emailCode, .resetCode: return "Enter the code we sent to \(emailAddress)."
        case .newPassword: return "Choose a new password for \(emailAddress)."
        case .secondFactor: return "Enter your verification code to continue."
        case .secondFactorOptions: return "Choose how to verify your account."
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .enterEmail:
            TextField(
                "", text: $emailAddress,
                prompt: Text(verbatim: "you@example.com").foregroundStyle(Ember.muted)
            )
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($focusedField, equals: .email)
                .onSubmit { Task { await continueWithEmail() } }
                .modifier(AuthInputStyle(focused: focusedField == .email))
                .onAppear { focusedField = .email }
                .accessibilityIdentifier("auth-email-field")
            primaryButton("Continue") { await continueWithEmail() }
            if SourcesOnboardingReplayAccess.isAvailable(email: emailAddress) {
                Button("Sign in to preview source setup") {
                    ActionRowHaptics.play()
                    SourcesOnboardingReplayAccess.requestPreview()
                    Task { await continueWithEmail() }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("signup-preview-source-setup")
            }
        case .loading:
            if errorMessage == nil {
                ProgressView().tint(Ember.ink).frame(maxWidth: .infinity)
            } else {
                primaryButton("Try again") { await beginSignIn() }
            }
        case .password:
            passwordField("Password", contentType: .password)
            primaryButton("Sign in") { ActionRowHaptics.play(); await submitPassword() }
            Button("Forgot password?") { Task { await startPasswordReset() } }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
            if signIn?.supportedFirstFactors?.contains(where: { $0.strategy == .emailCode }) == true {
                Button("Email me a sign-in code instead") { Task { await sendSignInCode() } }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        case .createPassword:
            passwordField("Password", contentType: .newPassword)
            SecureField("Confirm password", text: $confirmation)
                .textContentType(.newPassword)
                .textInputAutocapitalization(.never)
                .focused($focusedField, equals: .confirmation)
                .modifier(AuthInputStyle(focused: false))
                .padding(.top, 12)
            if legalConsentIsEnabled { legalConsent }
            primaryButton("Create account") { ActionRowHaptics.play(); await createAccount() }
        case .emailCode, .resetCode, .secondFactor:
            if isBackupCode {
                labeledField("Backup code", text: $code, contentType: .oneTimeCode)
                    .focused($focusedField, equals: .code)
            } else {
                FirstRunCodeBoxes(code: $code, focused: $focusedField, field: .code) {
                    Task { await submitCode() }
                }
            }
            primaryButton(step == .resetCode ? "Verify code" : "Continue") { await submitCode() }
            if step != .secondFactor {
                Button("Send a new code") { Task { await resendCode() } }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ember.muted)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                if canResendSecondFactor {
                    Button("Send a new code") { Task { await resendSecondFactor() } }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Ember.muted)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                if supportedSecondFactors.count > 1 {
                    Button("Use another method") { ActionRowHaptics.play(); step = .secondFactorOptions }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Ember.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        case .secondFactorOptions:
            ForEach(Array(supportedSecondFactors.enumerated()), id: \.offset) { _, factor in
                Button(secondFactorLabel(factor.strategy)) {
                    ActionRowHaptics.play()
                    Task { await selectSecondFactor(factor.strategy) }
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Ember.ink)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .padding(.horizontal, 18)
                .background(Ember.raised, in: .capsule)
                .overlay { Capsule().strokeBorder(Ember.outline) }
                .padding(.bottom, 10)
            }
        case .newPassword:
            passwordField("New password", contentType: .newPassword)
            SecureField("Confirm password", text: $confirmation)
                .textContentType(.newPassword)
                .textInputAutocapitalization(.never)
                .focused($focusedField, equals: .confirmation)
                .modifier(AuthInputStyle(focused: false))
                .padding(.top, 12)
            primaryButton("Save new password") { ActionRowHaptics.play(); await saveNewPassword() }
        case .additionalDetails:
            additionalDetailsFields
            primaryButton("Continue") { ActionRowHaptics.play(); await saveAdditionalDetails() }
        }
    }

    private func passwordField(_ label: String, contentType: UITextContentType) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label).font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ember.muted)
            SecureField(label, text: $password)
                .textContentType(contentType)
                .textInputAutocapitalization(.never)
                .focused($focusedField, equals: .password)
                .modifier(AuthInputStyle(focused: focusedField == .password))
        }
    }

    private func labeledField(
        _ label: String, text: Binding<String>, contentType: UITextContentType? = nil,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label).font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ember.muted)
            TextField(label, text: text)
                .textContentType(contentType)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .modifier(AuthInputStyle(focused: false))
        }
    }

    private func primaryButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            ActionRowHaptics.play()
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                if isWorking { ProgressView().tint(Ember.canvas) }
                Text(title)
            }
        }
        .buttonStyle(FirstRunPillStyle(kind: .primary))
        .disabled(isWorking)
        .padding(.top, 24)
    }

    @ViewBuilder private var additionalDetailsFields: some View {
        if signUp?.missingFields.contains(.firstName) == true {
            labeledField("First name", text: $firstName)
                .focused($focusedField, equals: .firstName)
                .padding(.bottom, 14)
        }
        if signUp?.missingFields.contains(.lastName) == true {
            labeledField("Last name", text: $lastName)
                .focused($focusedField, equals: .lastName)
                .padding(.bottom, 14)
        }
        if signUp?.missingFields.contains(.username) == true {
            labeledField("Username", text: $username)
                .focused($focusedField, equals: .username)
                .padding(.bottom, 14)
        }
        if signUp?.missingFields.contains(.legalAccepted) == true {
            legalConsent
        }
    }

    private var legalConsent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("I agree to the terms", isOn: $acceptedTerms)
                .tint(Ember.accent)
            HStack(spacing: 16) {
                if let value = clerk.environment?.displayConfig.termsUrl,
                   let url = URL(string: value) {
                    Link("Terms of Service", destination: url)
                }
                if let value = clerk.environment?.displayConfig.privacyPolicyUrl,
                   let url = URL(string: value) {
                    Link("Privacy Policy", destination: url)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Ember.ink)
        }
        .padding(.top, 18)
    }

    /// Screenshots open on a later step with no Clerk behind them; the app always starts at the
    /// address, so there is nothing to do here.
    private func start() async {}

    private func continueWithEmail() async {
        let identifier = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else {
            focusedField = .email
            return
        }
        guard identifier.contains("@"), identifier.split(separator: "@").count == 2,
              identifier.split(separator: "@")[1].contains(".") else {
            errorMessage = "Enter a valid email address."
            focusedField = .email
            return
        }
        guard clerk.environment != nil else { return }
        emailAddress = identifier
        focusedField = nil
        SourcesOnboardingProgress.recordAuthAttempt()
        await beginSignIn()
    }

    /// Signs in with the address; when Clerk has no account for it, makes one instead.
    private func beginSignIn() async {
        mode = .signIn
        signIn = nil
        signUp = nil
        step = .loading
        var isNew = false
        await perform {
            do {
                let attempt = try await clerk.auth.signIn(emailAddress)
                signIn = attempt
                await advance(attempt)
            } catch let error as ClerkAPIError
                where ["form_identifier_not_found", "invitation_account_not_exists"].contains(error.code) {
                isNew = true
            }
        }
        guard isNew else { return }
        mode = .signUp
        if passwordIsEnabled {
            step = .createPassword
        } else {
            await createAccount()
        }
    }

    private func createAccount() async {
        guard !passwordIsEnabled || !password.isEmpty else {
            errorMessage = "Enter a password to continue."
            focusedField = .password
            return
        }
        guard !passwordIsEnabled || password == confirmation else {
            errorMessage = "Passwords must match."
            focusedField = .confirmation
            return
        }
        guard !legalConsentIsEnabled || acceptedTerms else {
            errorMessage = "Accept the terms to continue."
            return
        }
        await perform {
            let attempt: SignUp
            if let signUp {
                attempt = try await signUp.update(password: password)
            } else {
                attempt = try await clerk.auth.signUp(
                    emailAddress: emailAddress,
                    password: passwordIsEnabled ? password : nil,
                    legalAccepted: legalConsentIsEnabled ? acceptedTerms : nil
                )
            }
            password = ""
            confirmation = ""
            signUp = attempt
            await advance(attempt)
        }
    }

    private func submitPassword() async {
        guard let signIn, !password.isEmpty else {
            errorMessage = "Enter your password to continue."
            focusedField = .password
            return
        }
        await perform {
            let attempt = try await signIn.authenticateWithPassword(password)
            password = ""
            self.signIn = attempt
            await advance(attempt)
        }
    }

    private func sendSignInCode() async {
        guard let signIn else { return }
        await perform {
            let attempt = try await signIn.sendEmailCode()
            self.signIn = attempt
            code = ""
            step = .emailCode
        }
    }

    private func startPasswordReset() async {
        guard let signIn else { return }
        await perform {
            let attempt = try await signIn.sendResetPasswordEmailCode()
            self.signIn = attempt
            code = ""
            step = .resetCode
        }
    }

    private func submitCode() async {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter the verification code."
            focusedField = .code
            return
        }
        await perform {
            switch step {
            case .emailCode where mode == .signUp:
                guard let signUp else { return }
                let attempt = try await signUp.verifyEmailCode(code)
                self.signUp = attempt
                await advance(attempt)
            case .emailCode, .resetCode:
                guard let signIn else { return }
                let attempt = try await signIn.verifyCode(code)
                self.signIn = attempt
                if step == .resetCode { step = .newPassword }
                else { await advance(attempt) }
            case .secondFactor:
                guard let signIn, let secondFactorType else { return }
                let attempt = try await signIn.verifyMfaCode(code, type: secondFactorType)
                self.signIn = attempt
                await advance(attempt)
            default: break
            }
        }
    }

    private func resendCode() async {
        await perform {
            switch step {
            case .emailCode where mode == .signUp:
                guard let signUp else { return }
                self.signUp = try await signUp.sendEmailCode()
            case .emailCode:
                guard let signIn else { return }
                self.signIn = try await signIn.sendEmailCode()
            case .resetCode:
                guard let signIn else { return }
                self.signIn = try await signIn.sendResetPasswordEmailCode()
            default: break
            }
            code = ""
        }
    }

    private func saveNewPassword() async {
        guard !password.isEmpty, password == confirmation else {
            errorMessage = "Passwords must match."
            return
        }
        guard let signIn else { return }
        await perform {
            let attempt = try await signIn.resetPassword(newPassword: password)
            password = ""
            confirmation = ""
            self.signIn = attempt
            await advance(attempt)
        }
    }

    private func saveAdditionalDetails() async {
        guard let signUp else { return }
        if signUp.missingFields.contains(.legalAccepted) && !acceptedTerms {
            errorMessage = "Accept the terms to continue."
            return
        }
        await perform {
            let attempt = try await signUp.update(
                firstName: signUp.missingFields.contains(.firstName) ? firstName : nil,
                lastName: signUp.missingFields.contains(.lastName) ? lastName : nil,
                username: signUp.missingFields.contains(.username) ? username : nil,
                legalAccepted: signUp.missingFields.contains(.legalAccepted) ? acceptedTerms : nil
            )
            self.signUp = attempt
            await advance(attempt)
        }
    }

    private func advance(_ attempt: SignUp) async {
        if attempt.status == .complete {
            await activate(attempt.createdSessionId)
        } else if attempt.unverifiedFields.contains(.emailAddress) {
            await perform {
                signUp = try await attempt.sendEmailCode()
                code = ""
                step = .emailCode
            }
        } else if attempt.missingFields.contains(where: { [.firstName, .lastName, .username, .legalAccepted].contains($0) }) {
            step = .additionalDetails
        } else if attempt.missingFields.contains(.password) {
            step = .createPassword
        } else {
            errorMessage = "This account needs another detail before it can be created. Please contact support."
        }
    }

    private func advance(_ attempt: SignIn) async {
        switch attempt.status {
        case .complete:
            await activate(attempt.createdSessionId)
        case .needsFirstFactor:
            if attempt.supportedFirstFactors?.contains(where: { $0.strategy == .password }) == true {
                step = .password
            } else if attempt.supportedFirstFactors?.contains(where: { $0.strategy == .emailCode }) == true {
                await sendSignInCode()
            } else {
                errorMessage = "This account uses another sign-in method. Go back and use Apple or Google."
            }
        case .needsSecondFactor:
            await prepareSecondFactor(attempt)
        case .needsNewPassword:
            step = .newPassword
        case .needsClientTrust:
            await prepareSecondFactor(attempt)
        case .needsIdentifier, .unknown:
            errorMessage = "We couldn’t continue with this email. Check it and try again."
        }
    }

    private func prepareSecondFactor(_ attempt: SignIn) async {
        let factors = attempt.supportedSecondFactors ?? []
        if factors.contains(where: { $0.strategy == .emailCode }) {
            await selectSecondFactor(.emailCode)
        } else if factors.contains(where: { $0.strategy == .phoneCode }) {
            await selectSecondFactor(.phoneCode)
        } else if factors.contains(where: { $0.strategy == .totp }) {
            await selectSecondFactor(.totp)
        } else if factors.contains(where: { $0.strategy == .backupCode }) {
            await selectSecondFactor(.backupCode)
        } else {
            errorMessage = "This account needs another verification method. Please contact support."
        }
    }

    private func secondFactorLabel(_ strategy: FactorStrategy) -> String {
        switch strategy {
        case .emailCode: return "Email a code"
        case .phoneCode: return "Text a code"
        case .totp: return "Authenticator app"
        case .backupCode: return "Backup code"
        default: return "Other method"
        }
    }

    private func selectSecondFactor(_ strategy: FactorStrategy) async {
        guard let signIn else { return }
        await perform {
            switch strategy {
            case .emailCode:
                self.signIn = try await signIn.sendMfaEmailCode()
                secondFactorType = .emailCode
            case .phoneCode:
                self.signIn = try await signIn.sendMfaPhoneCode()
                secondFactorType = .phoneCode
            case .totp:
                secondFactorType = .totp
            case .backupCode:
                secondFactorType = .backupCode
            default:
                errorMessage = "This verification method isn’t supported yet."
                return
            }
            code = ""
            step = .secondFactor
        }
    }

    private func resendSecondFactor() async {
        if case .emailCode? = secondFactorType { await selectSecondFactor(.emailCode) }
        else if case .phoneCode? = secondFactorType { await selectSecondFactor(.phoneCode) }
    }

    private func activate(_ sessionId: String?) async {
        guard let sessionId else {
            errorMessage = "The session could not be started. Please try again."
            return
        }
        await perform {
            try await clerk.auth.setActive(sessionId: sessionId)
            dismiss()
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        let wasWorking = isWorking
        isWorking = true
        errorMessage = nil
        defer { isWorking = wasWorking }
        do { try await operation() }
        catch { errorMessage = error.localizedDescription }
    }

    private func goBack() {
        focusedField = nil
        errorMessage = nil
        switch step {
        case .secondFactorOptions: step = .secondFactor
        case .enterEmail: dismiss()
        default:
            // Back to the address, to fix a typo or start over.
            signIn = nil
            signUp = nil
            password = ""
            confirmation = ""
            code = ""
            mode = .signIn
            step = .enterEmail
        }
    }
}

/// A roomy dark field, ringed in orange while it has focus.
private struct AuthInputStyle: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Ember.ink)
            .tint(Ember.accent)
            .padding(.horizontal, 18)
            .frame(height: 58)
            .background(Ember.raised, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(focused ? Ember.accent : Ember.outline, lineWidth: focused ? 2 : 1)
            }
    }
}

/// A six-digit code as six boxes over one hidden field, so the system's code suggestion and
/// paste still work. The box being typed has the orange ring; a full code submits itself.
private struct FirstRunCodeBoxes<Field: Hashable>: View {
    @Binding var code: String
    var focused: FocusState<Field?>.Binding
    let field: Field
    let complete: () -> Void

    private let length = 6

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .focused(focused, equals: field)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(height: 1)
                .opacity(0.02)
                .accessibilityLabel("Verification code")
                .accessibilityIdentifier("auth-code-field")
            HStack(spacing: 8) {
                ForEach(0..<length, id: \.self) { index in
                    box(index)
                }
            }
            .contentShape(.rect)
            .onTapGesture { focused.wrappedValue = field }
            .accessibilityHidden(true)
        }
        .onAppear { focused.wrappedValue = field }
        .onChange(of: code) { _, value in
            let digits = String(value.filter(\.isNumber).prefix(length))
            if digits != value { code = digits }
            if digits.count == length { complete() }
        }
    }

    private func box(_ index: Int) -> some View {
        let characters = Array(code)
        let isCurrent = focused.wrappedValue == field && index == min(characters.count, length - 1)
            && characters.count < length
        return ZStack {
            if characters.indices.contains(index) {
                Text(String(characters[index]))
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Ember.ink)
            } else if isCurrent {
                Capsule().fill(Ember.accent).frame(width: 2, height: 28)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 64)
        .background(Ember.raised, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isCurrent ? Ember.accent : Ember.outline, lineWidth: isCurrent ? 2 : 1)
        }
    }
}
