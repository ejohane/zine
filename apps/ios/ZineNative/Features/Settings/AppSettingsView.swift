import ClerkKit
import ClerkKitUI
import Observation
import SwiftUI
import UIKit

enum SettingsRoute: CaseIterable, Hashable {
    case sources
    case following
    case imports
    case zines
    case appearance
    case stats
    case status

    /// Settings > Insights' pages, shown only to admins (`GET /v1/me`).
    static func insights(isAdmin: Bool) -> [SettingsRoute] {
        isAdmin ? [.stats, .status] : []
    }
}

@MainActor
@Observable
final class SettingsStore {
    var isSignOutConfirmationPresented = false
    var isDeleteConfirmationPresented = false
    /// The failure alert's title: signing out or deleting the account.
    var failureTitle = "Couldn’t sign out"
    private(set) var isSigningOut = false
    private(set) var signOutError: String?

    func requestSignOut() {
        failureTitle = "Couldn’t sign out"
        isSignOutConfirmationPresented = true
    }

    func cancelSignOut() {
        isSignOutConfirmationPresented = false
    }

    func signOut(using action: () async throws -> Void) async {
        isSignOutConfirmationPresented = false
        isSigningOut = true
        signOutError = nil
        defer { isSigningOut = false }

        do {
            try await action()
        } catch is CancellationError {
            return
        } catch {
            signOutError = error.localizedDescription
        }
    }

    func dismissSignOutError() {
        signOutError = nil
    }
}

struct AppSettingsView: View {
    let client: APIClient
    /// The new API, for erasing the account's data there.
    let nextClient: NextAPIClient?
    let onSignedOut: () async -> Void
    /// Runs while still signed in, just before signing out (this device's push registration).
    var beforeSignOut: () async -> Void = {}

    @Environment(Clerk.self) private var clerk
    @Environment(\.zineTabNavigationActions) private var navigation
    @State private var store = SettingsStore()
    @State private var push = ZinePush.shared
    @State private var admin = ZineAdmin.shared
    @State private var isShowingSourcesReplay = false
    /// Empty: episodes open at their own link (the show's web page for a followed feed).
    @AppStorage(PodcastPlayer.preferenceKey) private var podcastPlayer = ""
    @AppStorage(NextBookmarkPreference.pageColourKey) private var usesNextBookmarkColour = NextBookmarkPreference.pageColourDefault

    init(
        client: APIClient,
        nextClient: NextAPIClient? = nil,
        beforeSignOut: @escaping () async -> Void = {},
        onSignedOut: @escaping () async -> Void = {}
    ) {
        self.client = client
        self.nextClient = nextClient
        self.beforeSignOut = beforeSignOut
        self.onSignedOut = onSignedOut
    }

    var body: some View {
        Group {
            if clerk.session?.tasks?.isEmpty == false {
                AuthView(isDismissible: false)
            } else {
                settingsContent
            }
        }
        .zineScreenChrome()
        .confirmationDialog(
            "Sign out of Zine?",
            isPresented: $store.isSignOutConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                ActionRowHaptics.play()
                Task {
                    await store.signOut {
                        await beforeSignOut()
                        try await clerk.auth.signOut()
                        await onSignedOut()
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                ActionRowHaptics.play()
                store.cancelSignOut()
            }
        } message: {
            Text("You’ll need to sign in again to sync your library and sources on this device.")
        }
        .confirmationDialog(
            "Delete your Zine account?",
            isPresented: $store.isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Delete Account", role: .destructive) {
                ActionRowHaptics.play()
                Task { await deleteAccount() }
            }
            Button("Cancel", role: .cancel) {
                ActionRowHaptics.play()
                store.isDeleteConfirmationPresented = false
            }
        } message: {
            Text("This erases your saves, zines, sources and history from Zine and deletes your sign-in. It can’t be undone.")
        }
        .alert(store.failureTitle, isPresented: signOutErrorBinding) {
            Button("OK", role: .cancel) { ActionRowHaptics.play(); store.dismissSignOutError() }
        } message: {
            Text(store.signOutError ?? "Please try again.")
        }
        .fullScreenCover(isPresented: $isShowingSourcesReplay) {
            ChooseSourcesView(client: client) {
                isShowingSourcesReplay = false
            }
        }
    }

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                settingsHeader
                accountCard

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionTitle("Your Zine")
                    if LegacySourcesAccess.isAvailable(email: clerk.user?.primaryEmailAddress?.emailAddress) {
                        sourcesCard
                    }
                    if nextClient != nil {
                        routeCard(.following, symbol: "dot.radiowaves.left.and.right", title: "Your sources",
                                  detail: "Podcasts, channels and blogs you follow", identifier: "settings-following")
                    }
                    importsCard
                    if nextClient != nil {
                        routeCard(.zines, symbol: "newspaper", title: "Zines",
                                  detail: "The ones you make and the ones friends send", identifier: "settings-zines")
                    }
                    appearanceCard
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Default podcast app", selection: $podcastPlayer) {
                            Text("None").tag("")
                            ForEach(PodcastPlayer.allCases) { player in
                                Text(player.title).tag(player.rawValue)
                            }
                        }
                        .strongHaptic(on: podcastPlayer)
                        .accessibilityIdentifier("settings-podcast-player")
                        Text("Used for episodes from shows you follow: Apple Podcasts opens the episode, Castro the episode when it can find it, the others the show. Links saved from a podcast app keep opening in that app.")
                            .font(.caption)
                            .foregroundStyle(ZineTheme.secondaryText)
                    }
                    .padding(20)
                    .background(ZineTheme.surface, in: .rect(cornerRadius: 22))
                    nextBookmarkCard
                }

                if !SettingsRoute.insights(isAdmin: admin.isAdmin).isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        settingsSectionTitle("Insights")
                        routeCard(.stats, symbol: "chart.bar.xaxis", title: "Your stats",
                                  detail: "What you opened, finished and saved", identifier: "settings-stats")
                        routeCard(.status, symbol: "waveform.path.ecg", title: "Status",
                                  detail: "Zine’s service, alerts and this device", identifier: "settings-status")
                        alertsCard
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionTitle("Account")
                    signOutButton
                    deleteAccountButton
                }

                if SourcesOnboardingReplayAccess.isAvailable(email: clerk.user?.primaryEmailAddress?.emailAddress) {
                    VStack(alignment: .leading, spacing: 12) {
                        settingsSectionTitle("Testing")
                        replaySourcesButton
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(ZineTheme.canvas)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .nextScreen("settings")
        .task(id: admin.isAdmin) {
            if admin.isAdmin { await push.refreshAuthorization() }
        }
    }

    /// A row that opens one of Settings' pages.
    private func routeCard(_ route: SettingsRoute, symbol: String, title: String, detail: String, identifier: String) -> some View {
        Group {
            if let navigate = navigation.settings {
                Button { navigate(route) } label: { routeCardLabel(symbol: symbol, title: title, detail: detail) }
            } else {
                NavigationLink(value: route) { routeCardLabel(symbol: symbol, title: title, detail: detail) }
            }
        }
        .buttonStyle(.zineHaptic)
        .accessibilityIdentifier(identifier)
    }

    private func routeCardLabel(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            SettingsIconTile(systemImage: symbol, isPrimary: false)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text(detail)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZineTheme.tertiaryText)
        }
        .padding(16)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(ZineTheme.border.opacity(0.65), lineWidth: 1)
        }
    }

    /// Service alerts as notifications: asked for here, never at launch.
    private var alertsCard: some View {
        HStack(spacing: 14) {
            SettingsIconTile(systemImage: "bell.badge", isPrimary: false)
            VStack(alignment: .leading, spacing: 4) {
                Text("Alerts")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text(alertsDetail)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch push.authorization {
            case .notDetermined:
                Button("Turn On") { Task { await push.requestPermission() } }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(ZineTheme.brandAccent)
                    .buttonStyle(.zineHaptic)
                    .accessibilityIdentifier("settings-alerts-enable")
            case .denied:
                Button("Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(ZineTheme.brandAccent)
                .buttonStyle(.zineHaptic)
            default:
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ZineTheme.brandAccent)
            }
        }
        .padding(16)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(ZineTheme.border.opacity(0.65), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-alerts")
    }

    private var alertsDetail: String {
        switch push.authorization {
        case .notDetermined: "A notification when something in Zine’s service needs attention"
        case .denied: "Off in iOS Settings"
        default: push.lastError.map { "On, but registering failed: \($0)" } ?? "On for this device"
        }
    }

    /// The bookmark page's colour. The new Home and bookmark page are no longer preview switches
    /// (friends alpha, Erik, 14 Dec 2026; see `NextHomePreference`).
    private var nextBookmarkCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Page colour from the creator's picture", isOn: $usesNextBookmarkColour)
                .tint(ZineTheme.brandAccent)
                .strongHaptic(on: usesNextBookmarkColour)
                .accessibilityIdentifier("settings-next-bookmark-colour")
            Text("Colours the bookmark page from the creator’s picture, always dark. Off, the page follows your light or dark appearance.")
                .font(.caption)
                .foregroundStyle(ZineTheme.secondaryText)
        }
        .padding(20)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 22))
    }

    private var settingsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MAKE IT YOURS")
                .font(.system(.caption, design: .rounded, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(ZineTheme.brandAccent)

            Text("Your reading,\nyour sources.")
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(ZineTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("Shape what arrives in Zine and how the app feels on this device.")
                .font(.system(.body, design: .rounded))
                .foregroundStyle(ZineTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var accountCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(ZineTheme.raised)
                Text(accountInitials)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(accountName)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text(accountDetail)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.title3)
                .foregroundStyle(ZineTheme.brandAccent)
                .accessibilityLabel("Signed in")
        }
        .padding(18)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(ZineTheme.border.opacity(0.7), lineWidth: 1)
        }
    }

    private var sourcesCard: some View {
        Group {
            if let navigate = navigation.settings {
                Button {
                    navigate(.sources)
                } label: {
                    sourcesCardLabel
                }
            } else {
                NavigationLink(value: SettingsRoute.sources) {
                    sourcesCardLabel
                }
            }
        }
        .buttonStyle(.zineHaptic)
        .accessibilityIdentifier("settings-sources")
    }

    private var sourcesCardLabel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                SettingsIconTile(systemImage: "dot.radiowaves.up.forward", isPrimary: true)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.brandAccent)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Sources")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(ZineTheme.primaryText)
                Text("Connect the places you follow and decide what flows into your Inbox and Library.")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                sourceChip("play.rectangle.fill")
                sourceChip("waveform.circle.fill")
                sourceChip("envelope.fill")
                sourceChip("bookmark.square.fill")
                sourceChip("dot.radiowaves.left.and.right")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(ZineTheme.border.opacity(0.75), lineWidth: 1)
        }
    }

    private var importsCard: some View {
        Group {
            if let navigate = navigation.settings {
                Button {
                    navigate(.imports)
                } label: {
                    importsCardLabel
                }
            } else {
                NavigationLink(value: SettingsRoute.imports) {
                    importsCardLabel
                }
            }
        }
        .buttonStyle(.zineHaptic)
        .accessibilityIdentifier("settings-imports")
    }

    private var importsCardLabel: some View {
        HStack(spacing: 14) {
            SettingsIconTile(systemImage: "tray.and.arrow.down.fill", isPrimary: false)

            VStack(alignment: .leading, spacing: 4) {
                Text("Imports")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text("Saves from Spotify, YouTube and X")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
            }

            Spacer()
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZineTheme.tertiaryText)
        }
        .padding(16)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(ZineTheme.border.opacity(0.65), lineWidth: 1)
        }
    }

    private var appearanceCard: some View {
        Group {
            if let navigate = navigation.settings {
                Button {
                    navigate(.appearance)
                } label: {
                    appearanceCardLabel
                }
            } else {
                NavigationLink(value: SettingsRoute.appearance) {
                    appearanceCardLabel
                }
            }
        }
        .buttonStyle(.zineHaptic)
        .accessibilityIdentifier("settings-appearance")
    }

    private var appearanceCardLabel: some View {
        HStack(spacing: 14) {
            SettingsIconTile(systemImage: "circle.lefthalf.filled", isPrimary: false)

            VStack(alignment: .leading, spacing: 4) {
                Text("Appearance")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(ZineTheme.primaryText)
                Text("System, light, or dark")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
            }

            Spacer()
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZineTheme.tertiaryText)
        }
        .padding(16)
        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(ZineTheme.border.opacity(0.65), lineWidth: 1)
        }
    }

    private var signOutButton: some View {
        Button(role: .destructive) {
            store.requestSignOut()
        } label: {
            HStack {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                Text(store.isSigningOut ? "Signing Out…" : "Sign Out")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                Spacer()
            }
            .padding(17)
            .frame(maxWidth: .infinity)
            .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.red.opacity(0.34), lineWidth: 1)
            }
        }
        .buttonStyle(.zineHaptic)
        .foregroundStyle(Color.red)
        .disabled(store.isSigningOut)
        .accessibilityIdentifier("settings-sign-out")
    }

    private var deleteAccountButton: some View {
        Button(role: .destructive) {
            store.isDeleteConfirmationPresented = true
        } label: {
            HStack {
                Image(systemName: "trash")
                Text("Delete Account")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                Spacer()
            }
            .padding(17)
            .frame(maxWidth: .infinity)
            .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.zineHaptic)
        .foregroundStyle(Color.red)
        .disabled(store.isSigningOut)
        .accessibilityIdentifier("settings-delete-account")
    }

    /// Erases the account's data on the new API, then deletes the Clerk user, which ends the session;
    /// Clerk's `user.deleted` webhook erases it on the previous service (apps/worker routes/auth.ts). Clerk's own check comes first, so nothing is erased when Clerk would
    /// refuse the delete. Errors show in the sign-out alert.
    private func deleteAccount() async {
        store.isDeleteConfirmationPresented = false
        store.failureTitle = "Couldn’t delete your account"
        await store.signOut {
            guard let user = clerk.user else { throw AccountDeletionError.notSignedIn }
            guard user.deleteSelfEnabled else { throw AccountDeletionError.turnedOff }
            await beforeSignOut()
            try await nextClient?.eraseAccountData()
            _ = try await user.delete()
            if clerk.session != nil { try? await clerk.auth.signOut() }
            await onSignedOut()
        }
    }

    private var replaySourcesButton: some View {
        Button {
            isShowingSourcesReplay = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(ZineTheme.brandAccent)
                Text("Replay source setup")
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(ZineTheme.primaryText)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ZineTheme.tertiaryText)
            }
            .padding(17)
            .frame(maxWidth: .infinity)
            .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.zineHaptic)
        .accessibilityIdentifier("settings-replay-sources")
    }

    private func settingsSectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(.caption2, design: .rounded, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(ZineTheme.tertiaryText)
            .padding(.leading, 3)
    }

    private func sourceChip(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ZineTheme.primaryText)
            .frame(width: 34, height: 30)
            .background(ZineTheme.raised, in: .rect(cornerRadius: 9))
    }

    private var accountName: String {
        let components = [clerk.user?.firstName, clerk.user?.lastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return components.isEmpty ? "Zine Reader" : components.joined(separator: " ")
    }

    private var accountDetail: String {
        clerk.user?.primaryEmailAddress?.emailAddress ?? "Signed in to Zine"
    }

    private var accountInitials: String {
        let initials = accountName.split(separator: " ").prefix(2).compactMap(\.first)
        return initials.isEmpty ? "Z" : String(initials)
    }

    private var signOutErrorBinding: Binding<Bool> {
        Binding(
            get: { store.signOutError != nil },
            set: { if !$0 { store.dismissSignOutError() } }
        )
    }
}

private struct SettingsIconTile: View {
    let systemImage: String
    let isPrimary: Bool

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: isPrimary ? 23 : 18, weight: .bold))
            .foregroundStyle(isPrimary ? ZineTheme.onAccent : ZineTheme.primaryText)
            .frame(width: isPrimary ? 48 : 42, height: isPrimary ? 48 : 42)
            .background(
                isPrimary ? ZineTheme.brandAccent : ZineTheme.raised,
                in: .rect(cornerRadius: isPrimary ? 15 : 13)
            )
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var storedAppearance = AppAppearance.system.rawValue

    private var selection: Binding<AppAppearance> {
        Binding(
            get: { AppAppearance(rawValue: storedAppearance) ?? .system },
            set: { storedAppearance = $0.rawValue }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose how Zine looks on this device. System follows your iPhone’s appearance setting.")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(ZineTheme.secondaryText)
                    .padding(.bottom, 8)

                ForEach(AppAppearance.allCases) { appearance in
                    Button {
                        selection.wrappedValue = appearance
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: appearance.systemImage)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(
                                    selection.wrappedValue == appearance
                                        ? ZineTheme.brandAccent
                                        : ZineTheme.primaryText
                                )
                                .frame(width: 42, height: 42)
                                .background(ZineTheme.raised, in: .rect(cornerRadius: 13))

                            Text(appearance.title)
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(ZineTheme.primaryText)

                            Spacer()

                            Image(
                                systemName: selection.wrappedValue == appearance
                                    ? "checkmark.circle.fill"
                                    : "circle"
                            )
                            .font(.title3)
                            .foregroundStyle(
                                selection.wrappedValue == appearance
                                    ? ZineTheme.brandAccent
                                    : ZineTheme.tertiaryText
                            )
                        }
                        .padding(16)
                        .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(
                                    selection.wrappedValue == appearance
                                        ? ZineTheme.brandAccent
                                        : ZineTheme.border.opacity(0.65),
                                    lineWidth: selection.wrappedValue == appearance ? 1.5 : 1
                                )
                        }
                    }
                    .buttonStyle(.zineHaptic)
                }

                NavigationLink {
                    WidgetAppearanceSettingsView()
                        .zinePushedDestinationChrome()
                } label: {
                    HStack {
                        Label("Widget backgrounds", systemImage: "rectangle.grid.2x2")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(ZineTheme.primaryText)
                    .padding(16)
                    .background(ZineTheme.surface, in: .rect(cornerRadius: 18))
                }
                .buttonStyle(.zineHaptic)
                .accessibilityIdentifier("settings-widget-backgrounds")
            }
            .padding(18)
        }
        .background(ZineTheme.canvas)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .zineScreenChrome()
    }
}

private enum AccountDeletionError: LocalizedError {
    case notSignedIn
    case turnedOff

    var errorDescription: String? {
        switch self {
        case .notSignedIn: "You’re not signed in. Sign in again, then delete your account."
        case .turnedOff: "Deleting accounts is turned off for Zine right now. Nothing was erased."
        }
    }
}

/// The previous service's Sources screen (Gmail newsletters, RSS, provider subscriptions). A new
/// account's sources live on the new API, which that screen never reaches, so it shows only for
/// the owner's account, whose Gmail newsletters still arrive through it (friends alpha, 14 Dec 2026).
enum LegacySourcesAccess {
    private static let ownerEmail = "ejohane@gmail.com"

    static func isAvailable(email: String?) -> Bool {
        email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == ownerEmail
    }
}
