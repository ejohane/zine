import ClerkKit
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    static let storageKey = "appAppearance"

    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@main
struct ZineNativeApp: App {
    @UIApplicationDelegateAdaptor(ZineAppDelegate.self) private var appDelegate
    private let configuration = AppConfiguration.current
    @AppStorage(AppAppearance.storageKey) private var storedAppearance = AppAppearance.system.rawValue

    init() {
        // `-next-perf-log` only: frame-timed intervals and the hitch counter.
        NextPerfFrames.start()
        NextPerf.sinceLaunchOnce("launch.app-init")
        ZineTheme.configureUIKitAppearance()
#if DEBUG
        if ScreenshotAppShellView.isActive {
            // Its own Clerk, on an unreachable host; the app's real one is never configured.
            ScreenshotAppShellView.prepare()
            return
        }
#endif
        if !ZineAppDelegate.isFixture { NextHomePreference.registerDefaults() }
        if configuration.isClerkConfigured {
            Clerk.configure(publishableKey: configuration.clerkPublishableKey)
        }
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(\.openURL, InAppBrowser.openURLAction)
                // The first run is always drawn dark (`FirstRunAppearance`).
                .preferredColorScheme(FirstRunAppearance.shared.isActive ? .dark : appearance.colorScheme)
                .zineAppTheme()
        }
    }

    private var appearance: AppAppearance {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-screenshot-light-mode") {
            return .light
        }
        if ProcessInfo.processInfo.arguments.contains("-screenshot-dark-mode") {
            return .dark
        }
#endif
        return AppAppearance(rawValue: storedAppearance) ?? .system
    }

    @ViewBuilder
    private var rootView: some View {
#if DEBUG
        if let screen = ScreenshotFirstRunView.screen {
            ScreenshotFirstRunView(screen: screen)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-gmail-connected-fixture") {
            ScreenshotOnboardingNewsletterView(connected: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-gmail-disconnected-fixture") {
            ScreenshotOnboardingNewsletterView(connected: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-x-connected-fixture") {
            ScreenshotOnboardingXView(connected: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-x-disconnected-fixture") {
            ScreenshotOnboardingXView(connected: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-rss-feeds-fixture") {
            ScreenshotOnboardingRssView(showsFeeds: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-rss-empty-fixture") {
            ScreenshotOnboardingRssView(showsFeeds: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-youtube-subscriptions-connected-fixture") {
            ScreenshotOnboardingProviderSubscriptionsView(showsConnectedSubscriptions: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-youtube-subscriptions-fixture") {
            ScreenshotOnboardingProviderSubscriptionsView(showsConnectedSubscriptions: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-choose-sources-connected-fixture") {
            ScreenshotChooseSourcesView(showsCompletedSource: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-choose-sources-fixture") {
            ScreenshotChooseSourcesView(showsCompletedSource: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-bookmark-detail-fixture") {
            ScreenshotBookmarkDetailView()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-article-reader-fixture") {
            ScreenshotArticleReaderView(unavailable: false)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-article-reader-unavailable-fixture") {
            ScreenshotArticleReaderView(unavailable: true)
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-today-story-fixture") {
            ScreenshotTodayStoryView()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-today-fixtures") {
            ScreenshotTodayView()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-daily-overview-fixture") {
            ScreenshotDailyOverviewView()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-daily-thread-fixture") {
            ScreenshotDailyThreadView()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-inbox-mutations-fixture") {
            ScreenshotInboxMutationShell()
        } else if ScreenshotAppShellView.isActive {
            ScreenshotAppShellView()
        } else if NextLibraryFixtureServer.isActive {
            ScreenshotNextLibraryShell()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-next-home-fixture") {
            ScreenshotNextHomeShell()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-home-fixtures") {
            ScreenshotHomeTabShell()
        } else if ProcessInfo.processInfo.arguments.contains("-screenshot-fixtures") {
            ScreenshotLibraryView()
        } else {
            configuredRootView
        }
#else
        configuredRootView
#endif
    }

    @ViewBuilder
    private var configuredRootView: some View {
        if configuration.isClerkConfigured {
            AppRootView(configuration: configuration)
                .environment(Clerk.shared)
#if DEBUG && targetEnvironment(simulator)
                .task { await SimulatorTestSignIn.runIfRequested(Clerk.shared) }
#endif
        } else {
            ConfigurationRequiredView()
        }
    }
}
