import ClerkKit
import ClerkKitUI
import Combine
import SwiftUI
import UIKit

struct ExternalBookmarkOpenEvent: Equatable {
    enum Change: Equatable {
        case promote
        case rollback
    }

    let id = UUID()
    let bookmark: Bookmark
    let openedAt: Date
    let change: Change
}

struct SearchCreatorRoute: Hashable {
    let bookmark: Bookmark
}

struct ZineTabNavigationActions {
    var home: ((HomeNavigationRoute) -> Void)?
    var homeSection: ((HomeSectionRoute) -> Void)?
    var bookmark: ((Bookmark) -> Void)?
    var settings: ((SettingsRoute) -> Void)?
    var creator: ((SearchCreatorRoute) -> Void)?
}

private struct ZineTabNavigationActionsKey: EnvironmentKey {
    static let defaultValue = ZineTabNavigationActions()
}

extension EnvironmentValues {
    var zineTabNavigationActions: ZineTabNavigationActions {
        get { self[ZineTabNavigationActionsKey.self] }
        set { self[ZineTabNavigationActionsKey.self] = newValue }
    }
}

struct AppRootView: View {
    let configuration: AppConfiguration

    @Environment(Clerk.self) private var clerk
    @State private var pendingBookmarkLink: BookmarkLinkRequest?
    @State private var pendingWidgetURL: URL?
    @State private var pendingZineLink: NextZineLinkRequest?
    @State private var pendingItemLink: NextItemLinkRequest?
    @State private var showsWidgetAppearance = false
    /// `zine://status`, from a tapped alert notification or a link: the Status screen.
    @State private var pendingStatusLink = false
    @State private var deepLinks = ZineDeepLinks.shared

    var body: some View {
        Group {
            if let user = clerk.user {
                AuthenticatedAppView(
                    configuration: configuration,
                    pendingBookmarkLink: $pendingBookmarkLink,
                    userID: user.id,
                    userCreatedAt: user.createdAt,
                    userEmail: user.primaryEmailAddress?.emailAddress,
                    pendingWidgetURL: $pendingWidgetURL,
                    pendingZineLink: $pendingZineLink,
                    pendingItemLink: $pendingItemLink,
                    pendingStatusLink: $pendingStatusLink
                )
                .id("\(user.id)-\(user.primaryEmailAddress?.emailAddress ?? "")-\(configuration.apiBaseURL.absoluteString)")
            } else {
                ZineAuthEntryView(nextAPIBaseURL: configuration.nextAPIBaseURL, zineCode: pendingZineLink?.code)
            }
        }
        .onChange(of: clerk.user?.id, initial: true) { _, userID in
            let scope = userID.map { JumpBackInWidgetScope(userID: $0, apiBaseURL: configuration.apiBaseURL) }
            JumpBackInWidgetPublisher.shared.activate(scope)
        }
        .sheet(isPresented: $showsWidgetAppearance) {
            NavigationStack {
                WidgetAppearanceSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { ActionRowHaptics.play(); showsWidgetAppearance = false }
                        }
                    }
            }
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL, let code = NextZineLink.code(from: url) {
                showsWidgetAppearance = false
                pendingZineLink = NextZineLinkRequest(code: code)
            } else if let url = activity.webpageURL, let code = NextItemLink.code(from: url) {
                showsWidgetAppearance = false
                pendingItemLink = NextItemLinkRequest(code: code)
            } else if let url = activity.webpageURL, let bookmarkID = BookmarkLink.bookmarkID(from: url) {
                showsWidgetAppearance = false
                pendingWidgetURL = nil
                pendingBookmarkLink = BookmarkLinkRequest(bookmarkID: bookmarkID)
            }
        }
        // A follow anywhere, first run included: Home offers tomorrow's edition
        // (docs/starter-edition.md). Here, because the root stays mounted through the welcome flow.
        .onReceive(NotificationCenter.default.publisher(for: NextSourcesFollowed.name).receive(on: RunLoop.main)) {
            ZineEditionReminder.shared.followed(NextSourcesFollowed.count($0))
        }
        .onChange(of: deepLinks.pending, initial: true) { _, url in
            guard let url else { return }
            deepLinks.pending = nil
            open(url)
        }
        .onOpenURL { url in open(url) }
    }

    private func open(_ url: URL) {
        if NextPush.isStatusLink(url) {
            showsWidgetAppearance = false
            pendingStatusLink = true
        } else if url.absoluteString == "zine://home" {
            // A morning edition notification: Home, as the widget's Home link opens it.
            showsWidgetAppearance = false
            pendingBookmarkLink = nil
            pendingWidgetURL = URL(string: "zine://widget/home")
        } else if let code = NextZineLink.code(from: url) {
            showsWidgetAppearance = false
            pendingZineLink = NextZineLinkRequest(code: code)
        } else if let code = NextItemLink.code(from: url) {
            showsWidgetAppearance = false
            pendingItemLink = NextItemLinkRequest(code: code)
        } else if let bookmarkID = BookmarkLink.bookmarkID(from: url) {
            showsWidgetAppearance = false
            pendingWidgetURL = nil
            pendingBookmarkLink = BookmarkLinkRequest(bookmarkID: bookmarkID)
        } else if url.absoluteString == "zine://widget/appearance" {
            pendingBookmarkLink = nil
            pendingWidgetURL = nil
            showsWidgetAppearance = true
        } else if let link = JumpBackInWidgetLink(url: url), link.opensLink {
            showsWidgetAppearance = false
            openInItsApp(link)
        } else if JumpBackInWidgetLink(url: url) != nil || url.absoluteString == "zine://widget/home" {
            showsWidgetAppearance = false
            pendingBookmarkLink = nil
            pendingWidgetURL = url
        } else {
            Task { try? await Clerk.shared.handle(url) }
        }
    }

    /// A widget tap on an item whose app only has a custom scheme, which a widget cannot open itself
    /// (a Kindle book in a snapshot from before it had an https link). The link
    /// comes from Zine's own snapshot, never from the tapped URL. Without that app, the bookmark
    /// page opens as before.
    private func openInItsApp(_ link: JumpBackInWidgetLink) {
        pendingBookmarkLink = nil
        let page = JumpBackInWidgetLink(scope: link.scope, bookmarkID: link.bookmarkID).url
        guard let snapshot = JumpBackInWidgetStorage().load(), snapshot.scope == link.scope,
              let target = snapshot.items.first(where: { $0.id == link.bookmarkID })?.link
        else {
            pendingWidgetURL = page
            return
        }
        pendingWidgetURL = nil
        let tapped = Date()
        UIApplication.shared.open(target) { opened in
            guard opened else {
                pendingWidgetURL = page
                return
            }
            WidgetOpenOutbox().add(WidgetOpen(at: tapped, scope: link.scope, bookmarkID: link.bookmarkID, link: target))
            NotificationCenter.default.post(name: .zineWidgetOpenRecorded, object: nil)
        }
    }
}

extension Notification.Name {
    /// A widget tap was passed on to another app and waits in `WidgetOpenOutbox`.
    static let zineWidgetOpenRecorded = Notification.Name("ZineWidgetOpenRecorded")
}

private struct WidgetBookmarkRoute: Hashable {
    let bookmark: Bookmark
}

struct AuthenticatedAppView: View {
    private enum SourcesPresentation {
        case firstUse
        case replay
    }

    private enum AppTab: Hashable {
        case home
        case library
        case people
        case inbox
        case search
    }

    private enum SettingsEntryRoute: Hashable {
        case root
    }

    @Binding var pendingBookmarkLink: BookmarkLinkRequest?
    @State private var bookmarkLinkError: String?

    @Environment(\.scenePhase) private var scenePhase
    @Binding private var pendingWidgetURL: URL?
    @State private var widgetOpenError: String?
    /// A zine link opened from Messages or Safari, shown over everything.
    @Binding private var pendingZineLink: NextZineLinkRequest?
    /// An item someone shared by link (`myzine.app/s/…`), shown over everything.
    @Binding private var pendingItemLink: NextItemLinkRequest?
    /// `zine://status` (a tapped alert notification): the Status screen, over everything.
    @Binding private var pendingStatusLink: Bool
    /// Usage events for this user (`POST /v1/activity`); nil in screenshot fixtures.
    private let activityRecorder: NextActivityRecorder?
    /// When the app last went to the background, for a new `session_started` after 30 minutes.
    @State private var leftAt: Date?
    /// When the app last came to the front, for `app_backgrounded`'s `foregroundSeconds`.
    @State private var activeSince = Date()
    @State private var sessionStarted = false
    @State private var admin = ZineAdmin.shared
    @State private var deepLinks = ZineDeepLinks.shared

    private let configuration: AppConfiguration
    private let userID: String
    @State private var session: AuthenticatedAppSession
    /// The new API, for screens rebuilt on it (Home first).
    private let nextClient: NextAPIClient
    @AppStorage(NextHomePreference.key) private var usesNextHome = false
    @AppStorage(NextBookmarkPreference.key) private var usesNextBookmark = false
    private var client: APIClient { session.client }
    private var inboxCache: InboxCache { session.inboxCache }
    private var libraryCache: LibraryCache { session.libraryCache }
    private var offlineLibrarySynchronizer: OfflineLibrarySynchronizer { session.offlineLibrarySynchronizer }
    private var commandSession: NativeCommandSession { session.commandSession }
    private var homeStore: HomeStore { session.homeStore }
    @State private var sourcesPresentation: SourcesPresentation?
    @State private var isShowingAddBookmark = false
    @State private var librarySelection: Bookmark?
    @State private var libraryColumn = NavigationSplitViewColumn.sidebar
    /// Both columns from the start: `.automatic` closes the sidebar on an opened Duo, which hides
    /// Search's field and results behind an empty detail pane.
    @State private var libraryVisibility = NavigationSplitViewVisibility.doubleColumn
    @State private var libraryVisibilityBeforeReading = NavigationSplitViewVisibility.doubleColumn
    @State private var immersiveReaders: Set<UUID> = []
    @State private var search = ""
    @State private var searchTabReselection = 0
    @State private var selectedTab = AppTab.home
    @State private var navigationPath = NavigationPath()
    @State private var homeTabReselection = 0
    @State private var inboxTabReselection = 0
    @State private var inboxTitleCollapseState = ListTitleCollapseState()
    @State private var libraryTabReselection = 0
    @State private var homeTitleCollapseState = ListTitleCollapseState()
    @State private var libraryTitleCollapseState = ListTitleCollapseState()
    @State private var searchTitleCollapseState = ListTitleCollapseState()
    @State private var homeRevision = 0
    @State private var nextWidgetRevision = 0
    @State private var widgetPodcastLinks: [String: URL] = [:]
    @State private var libraryRevision = 0
    @State private var offlineSyncRevision = 0
    @State private var externalOpenEvent: ExternalBookmarkOpenEvent?
    @State private var externalOpenError: String?
    @Namespace private var navigationTransition
    /// An opened iPhone Duo: its fold runs top to bottom and the tab bar sits on the right.
    @State private var hasVerticalFold = false
    /// New Home's own stack inside the Home tab. On an opened Duo the bookmark page is pushed
    /// here, so the tab bar stays beside it and the system places its back button and items.
    @State private var nextHomePath = NavigationPath()
    /// New Library's own stack inside the Library tab.
    @State private var nextLibraryPath = NavigationPath()
    /// The People tab's own stack (new Home only).
    @State private var nextPeoplePath = NavigationPath()
    /// The Search tab's own stack with new Home on; the older Home's Search shares the shell's.
    @State private var searchPath = NavigationPath()

    init(configuration: AppConfiguration, pendingBookmarkLink: Binding<BookmarkLinkRequest?> = .constant(nil), userID: String, userCreatedAt: Date, userEmail: String?, initialSession: AuthenticatedAppSession? = nil, pendingWidgetURL: Binding<URL?> = .constant(nil), pendingZineLink: Binding<NextZineLinkRequest?> = .constant(nil), pendingItemLink: Binding<NextItemLinkRequest?> = .constant(nil), pendingStatusLink: Binding<Bool> = .constant(false)) {
        self.configuration = configuration
        _pendingZineLink = pendingZineLink
        _pendingItemLink = pendingItemLink
        _pendingStatusLink = pendingStatusLink
        self._pendingBookmarkLink = pendingBookmarkLink
        self.userID = userID
        _pendingWidgetURL = pendingWidgetURL
        let replayRequested = SourcesOnboardingReplayAccess.consumePreviewRequest(
            verifiedEmail: userEmail
        )
        let shouldPresentFirstUse = SourcesOnboardingProgress.shouldPresent(
            userID: userID,
            createdAt: userCreatedAt
        )
        _sourcesPresentation = State(initialValue: replayRequested
            ? .replay
            : (shouldPresentFirstUse ? .firstUse : nil))
        let localToken = configuration.nextAPILocalToken
        let cacheID = Self.cacheID(userID: userID, configuration: configuration)
        // The token is kept in memory until shortly before it expires, so a request only goes to
        // the main actor (where Clerk hands tokens out) about once a minute, not every time.
        let tokens = NextTokenCache.shared(for: userID) { @MainActor in
            guard let token = try await Clerk.shared.auth.getToken() else {
                throw NextAPIError.missingSession
            }
            return token
        }
        nextClient = NextAPIClient(
            baseURL: configuration.nextAPIBaseURL,
            tokenProvider: {
                if let localToken { return localToken }
                return try await tokens.token()
            },
            tokenRejected: { tokens.invalidate() },
            peopleCache: ZineAppDelegate.isFixture ? nil : NextPeopleCache.shared(for: cacheID)
        )
        let activityClient = nextClient
        activityRecorder = ZineAppDelegate.isFixture || localToken != nil ? nil : NextActivityRecorder(
            fileURL: NextActivityRecorder.fileURL(userID: userID),
            send: { try await activityClient.sendActivity($0) })
        // Start reading new Home's cached answers now, off the main thread, so they are ready by
        // Home's first frame.
        if UserDefaults.standard.bool(forKey: NextHomePreference.key) {
            _ = NextHomeCache.shared(for: cacheID)
        }
        _session = State(initialValue: initialSession ?? AuthenticatedAppSession(
            baseURL: configuration.apiBaseURL, userID: userID,
            tokenProvider: {
                guard let token = try await Clerk.shared.auth.getToken() else {
                    throw APIError.missingSession
                }
                return token
            }
        ))
    }

    var body: some View {
        if let sourcesPresentation {
            if usesNextHome {
                // The new app's first run: your zine, podcasts, YouTube, and how to save.
                NextWelcomeView(client: nextClient, pendingZineLink: $pendingZineLink) {
                    finishSourcesPresentation(sourcesPresentation)
                }
                .environment(\.nextActivity, NextActivityLog(recorder: activityRecorder))
                // A new account starts here, before the shell: its session and first-run steps
                // are recorded and sent from here too.
                .task { await runActivity() }
                .onChange(of: scenePhase) { _, phase in activityPhaseChanged(phase) }
            } else {
                ChooseSourcesView(client: client, configuration: configuration) {
                    finishSourcesPresentation(sourcesPresentation)
                }
            }
        } else {
            appShell
        }
    }

    /// A Debug build on a local copy of the API shows that copy's owner, not the signed-in user, so
    /// what it saves on the device stays apart from the user's own.
    private static func cacheID(userID: String, configuration: AppConfiguration) -> String {
        configuration.nextAPILocalToken == nil ? userID : "local-copy-\(userID)"
    }

    private func finishSourcesPresentation(_ presentation: SourcesPresentation) {
        if presentation == .firstUse {
            SourcesOnboardingProgress.markCompleted(userID: userID)
        }
        sourcesPresentation = nil
    }

    private var isReaderImmersive: Bool { !immersiveReaders.isEmpty }

    private var usesLibraryBrowser: Bool {
        selectedTab == .library || selectedTab == .search
    }

    /// The Home tab shows new Home.
    private var showsNextHome: Bool {
        selectedTab == .home && usesNextHome
    }

    /// Waits a moment while new Home is on screen, so legacy work starts after new Home's own
    /// requests; at once otherwise. False when the wait was cancelled (a newer revision took over).
    private func deferredBehindNextHome() async -> Bool {
        guard showsNextHome else { return true }
        try? await Task.sleep(for: .seconds(3))
        return !Task.isCancelled
    }

    private var appShell: some View {
        GeometryReader { geometry in
            tabStack
                .environment(\.articleReaderWindowIsPortrait, geometry.size.height >= geometry.size.width)
                .onChange(of: NextHomeLayout.verticalFold(division: geometry.zineDivision) != nil, initial: true) {
                    hasVerticalFold = $1
                }
        }
        // The full-screen reader opens over the whole shell, so it stays open while the app is away.
        .modifier(NextReaderPresenter(client: nextClient, cache: nextItemCache))
        .environment(\.nativeCommandSession, commandSession)
        .environment(\.nextAPIClient, nextClient)
        .environment(\.nextItemCache, nextItemCache)
        .environment(\.nextSearchHistoryKey, "zine.search.history.\(userID)")
        .environment(\.recordNextOpen, NextOpenRecorder { recordNextOpen($0, context: $1) })
        .environment(\.nextActivity, NextActivityLog(recorder: activityRecorder))
        // Status is for admins; a non-admin's `zine://status` link is dropped.
        .sheet(isPresented: Binding(
            get: { pendingStatusLink && admin.isAdmin },
            set: { pendingStatusLink = $0 })) {
            NavigationStack {
                NextStatusView(client: nextClient)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { ActionRowHaptics.play(); pendingStatusLink = false }
                        }
                    }
            }
            .environment(\.nextActivity, NextActivityLog(recorder: activityRecorder))
        }
        .task {
            // Usage events record for everyone. Push registers for everyone who allowed it (a new
            // reader's morning edition); alerts and the Status screen are for admins.
            await ZineAdmin.shared.load(client: nextClient, userID: userID)
            await ZinePush.shared.activate(client: nextClient, userID: userID)
            if !ZineAdmin.shared.isAdmin { pendingStatusLink = false }
            await runActivity()
        }
        .onChange(of: scenePhase) { _, phase in activityPhaseChanged(phase) }
        .onChange(of: deepLinks.pushOpened, initial: true) { _, kind in
            guard let kind else { return }
            deepLinks.pushOpened = nil
            NextActivityLog(recorder: activityRecorder).record(
                NextActivityEvent(.pushOpened, props: ["kind": .string(kind)]))
        }
        .environment(\.articleReaderImmersion, ArticleReaderImmersionAction { id, immersive in
            if immersive { immersiveReaders.insert(id) } else { immersiveReaders.remove(id) }
        })
    }

    private func libraryBrowser<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationSplitView(columnVisibility: $libraryVisibility, preferredCompactColumn: $libraryColumn) {
            content()
                .zineRootNavigationChrome(
                    compactTitle: selectedCompactRootTitle?.title,
                    collapseProgress: selectedCompactRootTitle?.progress ?? 0,
                    collapseState: selectedTitleCollapseState
                )
                .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 420)
        } detail: {
            NavigationStack {
                Group {
                    if let bookmark = librarySelection {
                        bookmarkDestination(for: bookmark)
                            .id(bookmark.id)
                    } else {
                        ContentUnavailableView("Select a bookmark", systemImage: "books.vertical",
                            description: Text("Choose an item to read or view its details."))
                            .background(ZineTheme.canvas)
                    }
                }
                .navigationDestination(for: Bookmark.self) { bookmark in
                    bookmarkDestination(for: bookmark)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .toolbarVisibility(isReaderImmersive ? .hidden : .visible, for: .tabBar)
    }

    private var tabStack: some View {
        shellStack
        .environment(\.nativeCommandSession, commandSession)
        .fullScreenCover(item: $pendingZineLink) { request in
            NextZineReaderView(code: request.code, client: nextClient, saved: markBookmarkContentChanged)
        }
        .sheet(item: $pendingItemLink) { request in
            NextSharedItemView(
                code: request.code, client: nextClient, saved: markBookmarkContentChanged,
                openSaved: { itemID in pendingBookmarkLink = BookmarkLinkRequest(bookmarkID: itemID) })
                .presentationDetents([.large])
        }
        .sheet(isPresented: $isShowingAddBookmark) {
            AddBookmarkSheet(
                client: BookmarkShareClient.live(
                    baseURL: nextClient.baseURL,
                    session: nextClient.session,
                    tokenProvider: { try await nextClient.tokenProvider() }
                ),
                onSaved: markBookmarkContentChanged
            )
        }
        .task(id: pendingBookmarkLink?.id) {
            guard let request = pendingBookmarkLink else { return }
            if JumpBackInWidgetItem.isNextItemID(request.bookmarkID) {
                // A new-API item link (such as the Claude widget's myzine.app/item/itm_… permalink):
                // the new bookmark page on Home's stack, which reads it through the signed-in API.
                pendingBookmarkLink = nil
                navigationPath = NavigationPath()
                nextHomePath = NavigationPath()
                selectedTab = .home
                let route = NextBookmarkRoute(id: request.bookmarkID, origin: NextOpenContext(surface: "link"))
                if usesNextHome { nextHomePath.append(route) } else { navigationPath.append(route) }
                return
            }
            do {
                // Resolve through the signed-in API; links never bypass ownership checks.
                let bookmark = try await client.getBookmark(id: request.bookmarkID)
                try Task.checkCancellation()
                guard pendingBookmarkLink?.id == request.id else { return }
                selectedTab = .library
                resetStack(.library)
                push(bookmark)
                pendingBookmarkLink = nil
            } catch {
                guard !Task.isCancelled, pendingBookmarkLink?.id == request.id else { return }
                pendingBookmarkLink = nil
                bookmarkLinkError = "This bookmark couldn’t be opened. Check your connection and that it belongs to the signed-in Zine account."
            }
        }
        .task {
            commandSession.navigate = navigateCommand
            commandSession.reloadHome = { await homeStore.reload() }
            commandSession.queryLibrary = { query in
                let target: AppTab = query.search.isEmpty ? .library : .search
                let route = query.search.isEmpty ? "library" : "search"
                selectedTab = target
                resetStack(target)
                for _ in 0..<100 {
                    if commandSession.route == route, let apply = commandSession.applyLibraryQuery {
                        await apply(query)
                        // The view task may supersede the explicit reload after bindings change.
                        for _ in 0..<2500 {
                            if let library = commandSession.library,
                               library.activeQuery == query, !library.isReloading { return }
                            try await Task.sleep(for: .milliseconds(20))
                        }
                        throw CommandError("library_query_timed_out")
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
                throw CommandError("library_navigation_timed_out")
            }
            #if DEBUG
            await AppShellFixtureDriver.run(
                openSettings: openSettings, openSettingsPage: tabNavigationActions.settings,
                openBookmark: openNextBookmark,
                back: {
                    if !nextHomePath.isEmpty { nextHomePath.removeLast() }
                    else if !nextLibraryPath.isEmpty { nextLibraryPath.removeLast() }
                    else if !nextPeoplePath.isEmpty { nextPeoplePath.removeLast() }
                    else if !searchPath.isEmpty { searchPath.removeLast() }
                    else if !navigationPath.isEmpty { navigationPath.removeLast() }
                },
                pathCounts: { (navigationPath.count, nextHomePath.count, nextLibraryPath.count) },
                selectTab: { name in
                    let tabs: [String: AppTab] = ["home": .home, "library": .library, "people": .people, "search": .search, "inbox": .inbox]
                    if let tab = tabs[name] { tabSelection.wrappedValue = tab }
                })
            #endif
            #if DEBUG && targetEnvironment(simulator)
            if let bridge = SimulatorCommandBridge(session: commandSession) { await bridge.run() }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .zineBookmarkSaved)) { _ in
            markBookmarkContentChanged()
        }
        .task(id: homeStore.widgetItems) {
            guard !usesNextHome, let items = homeStore.widgetItems else { return }
            let scope = JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL)
            await JumpBackInWidgetPublisher.shared.publish(items, scope: scope)
        }
        // New Home's widget feed: on launch, when new Home is switched on or off, and on each
        // return to the foreground (opens made elsewhere, such as the web app).
        .task(id: NextWidgetRefresh(usesNextHome: usesNextHome, revision: nextWidgetRevision)) {
            if usesNextHome {
                await publishNextWidget()
            } else if let items = homeStore.widgetItems {
                let scope = JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL)
                await JumpBackInWidgetPublisher.shared.publish(items, scope: scope)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .zineWidgetOpenRecorded).receive(on: RunLoop.main)) { _ in
            nextWidgetRevision += 1
        }
        .task(id: pendingWidgetURL) {
            guard let url = pendingWidgetURL else { return }
            defer { if pendingWidgetURL == url { pendingWidgetURL = nil } }
            if url.absoluteString == "zine://widget/home" {
                navigationPath = NavigationPath()
                nextHomePath = NavigationPath()
                selectedTab = .home
                return
            }
            guard let link = JumpBackInWidgetLink(url: url) else { return }
            guard link.scope == JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL) else {
                widgetOpenError = "Open this bookmark with the Zine account that added the widget."
                return
            }
            if JumpBackInWidgetItem.isNextItemID(link.bookmarkID) {
                // From new Home's feed: the new bookmark page, on Home's own stack.
                navigationPath = NavigationPath()
                nextHomePath = NavigationPath()
                selectedTab = .home
                let route = NextBookmarkRoute(id: link.bookmarkID, origin: NextOpenContext(surface: "widget"))
                if usesNextHome { nextHomePath.append(route) } else { navigationPath.append(route) }
                return
            }
            do {
                let bookmark = try await client.getBookmark(id: link.bookmarkID)
                try Task.checkCancellation()
                navigationPath = NavigationPath()
                nextHomePath = NavigationPath()
                selectedTab = .home
                push(WidgetBookmarkRoute(bookmark: bookmark))
            } catch is CancellationError {
                // A newer widget tap or sign-out superseded this request.
            } catch {
                widgetOpenError = "This bookmark couldn’t be opened. Check your connection and try again in Zine."
            }
        }
        // With new Home on, the older Home's reload (still read by the Inbox tab and the Jump
        // Back In widget) and the offline library sync wait a few seconds at launch and on
        // return to the foreground, so they do not compete with new Home's own requests and first
        // frames. Deferred, never dropped: a newer revision restarts the wait.
        .task(id: homeRevision) {
            guard await deferredBehindNextHome() else { return }
            await homeStore.reload()
        }
        .task(id: offlineSyncRevision) {
            guard await deferredBehindNextHome() else { return }
            await offlineLibrarySynchronizer.synchronize()
        }
        .onChange(of: externalOpenEvent, initial: true) { _, event in
            guard let event else { return }
            switch event.change {
            case .promote:
                homeStore.promoteOpened(event.bookmark, at: event.openedAt)
            case .rollback:
                homeStore.rollbackOpened(id: event.bookmark.id, openedAt: event.openedAt)
            }
        }
        .onChange(of: usesNextHome) { _, usesNextHome in
            // Home's own stack belongs to new Home; the older Home never shows it. Turned off in
            // Settings opened from new Home: its pages move to the shell's path, so Settings stays.
            if !usesNextHome && !nextHomePath.isEmpty { navigationPath = nextHomePath }
            nextHomePath = NavigationPath()
            nextLibraryPath = NavigationPath()
            nextPeoplePath = NavigationPath()
            if !usesNextHome && selectedTab == .people { selectedTab = .home }
            searchPath = NavigationPath()
            // Turned on in Settings: SwiftUI drops the shell's pushed pages when Home's own stack
            // appears under them and shows new Home. Keep the path the same, or the next push
            // (the gear) would stack a second Settings on a page no longer shown.
            if usesNextHome { navigationPath = NavigationPath() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                nextWidgetRevision += 1
                homeRevision += 1
                libraryRevision += 1
                offlineSyncRevision += 1
            }
        }
        .alert((bookmarkLinkError != nil || widgetOpenError != nil) ? "Couldn’t open bookmark" : "Couldn’t update Jump Back In", isPresented: Binding(
            get: { bookmarkLinkError != nil || widgetOpenError != nil || externalOpenError != nil },
            set: { if !$0 { bookmarkLinkError = nil; widgetOpenError = nil; externalOpenError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bookmarkLinkError ?? widgetOpenError ?? externalOpenError ?? "Please try again.")
        }
    }

    /// With new Home on, the tab view is the root and every tab has its own stack (Home's,
    /// Library's, and one each for Search and Inbox). A stack nested in a tab of a stack that holds
    /// the tab view shares that stack's one navigation controller: with new Home's and new
    /// Library's stacks both nested, the system's Back wrote to whichever had appeared last, so
    /// after a visit to Library, Back from a Home page left it in Home's path and it reappeared
    /// under the next page. The older Home keeps the shell's stack around the tab view.
    @ViewBuilder
    private var shellStack: some View {
        if usesNextHome {
            tabs
                .environment(\.zineTabNavigationActions, tabNavigationActions)
        } else {
            NavigationStack(path: $navigationPath) {
                tabs
                    .navigationTitle(selectedRootTitle)
                    .navigationBarTitleDisplayMode(.inline)
                    .zineRootNavigationChrome(
                        compactTitle: usesLibraryBrowser ? nil : selectedCompactRootTitle?.title,
                        collapseProgress: selectedCompactRootTitle?.progress ?? 0,
                        collapseState: selectedTitleCollapseState,
                        barVisibility: isReaderImmersive ? .hidden : .visible
                    )
                    .toolbar { legacyShellToolbar }
                    .environment(\.zineTabNavigationActions, tabNavigationActions)
                    .transform { shellDestinations($0) }
            }
        }
    }

    /// A tab's own stack with new Home on (see `shellStack`): the root keeps the bar the shell's
    /// stack gave it, and every pushed page is declared. The older Home's tabs share the shell's.
    @ViewBuilder
    private func tabRoot<Content: View>(
        path: Binding<NavigationPath>, compactTitle: String?, collapseState: ListTitleCollapseState,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if usesNextHome {
            NavigationStack(path: path) {
                content()
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
                    .zineRootNavigationChrome(
                        compactTitle: compactTitle, collapseProgress: 0, collapseState: collapseState,
                        barVisibility: isReaderImmersive ? .hidden : .visible
                    )
                    .zineTabStackRoot(showsTabBar: !isReaderImmersive)
                    .transform { shellDestinations($0) }
            }
            .environment(\.zineTabStackPageTabBar, .hidden)
        } else {
            content()
        }
    }

    private var tabs: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                if usesNextHome {
                    nextHome
                } else {
                HomeView(
                    client: client,
                    store: homeStore,
                    density: .compact,
                    onContentChanged: markBookmarkContentChanged,
                    onExternalOpen: handleExternalOpen,
                    onHomeItemExternalOpen: handleHomeItemExternalOpen,
                    tabReselection: homeTabReselection,
                    transitionNamespace: navigationTransition,
                    registersNavigationDestinations: false,
                    titleCollapseState: homeTitleCollapseState
                )
                .tint(ZineTheme.brandAccent)
                }
            }

            Tab("Inbox", systemImage: "tray", value: AppTab.inbox) {
                if usesNextHome {
                    nextInbox
                } else {
                tabRoot(path: $navigationPath, compactTitle: "Inbox", collapseState: inboxTitleCollapseState) {
                HomeSectionListView(
                    route: .inbox,
                    client: client,
                    inboxCache: inboxCache,
                    initialItems: homeStore.inboxPreviewItems,
                    // With new Home on, the tab shows the inbox Home's Inbox row shows.
                    nextClient: usesNextHome ? nextClient : nil,
                    onContentChanged: markBookmarkContentChanged,
                    onExternalOpen: handleExternalOpen,
                    tabReselection: inboxTabReselection,
                    title: "Inbox",
                    background: ZineTheme.canvas,
                    refreshRevision: libraryRevision,
                    titleCollapseState: inboxTitleCollapseState
                )
                .tint(ZineTheme.brandAccent)
                }
                }
            }

            if usesNextHome {
                Tab("People", systemImage: "person.2", value: AppTab.people) {
                    nextPeople
                }
            }

            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                if usesNextHome {
                    nextLibrary
                } else {
                libraryBrowser {
                    LibraryView(
                        client: client,
                        cache: libraryCache,
                        refreshRevision: libraryRevision,
                        onContentChanged: markHomeChanged,
                        onExternalOpen: handleExternalOpen,
                        tabReselection: libraryTabReselection,
                        transitionNamespace: navigationTransition,
                        titleCollapseState: libraryTitleCollapseState
                    )
                }
                .tint(ZineTheme.brandAccent)
                }
            }

            Tab(value: AppTab.search) {
                if usesNextHome {
                    nextSearch
                } else {
                tabRoot(path: $searchPath, compactTitle: nil, collapseState: searchTitleCollapseState) {
                libraryBrowser {
                    LibraryView(
                        client: client,
                        cache: libraryCache,
                        searchText: $search,
                        searchHistoryKey: "zine.search.history.\(userID)",
                        refreshRevision: libraryRevision,
                        onContentChanged: markHomeChanged,
                        onExternalOpen: handleExternalOpen,
                        tabReselection: searchTabReselection,
                        transitionNamespace: navigationTransition,
                        titleCollapseState: searchTitleCollapseState
                    )
                    .nextScreen("search")
                }
                .tint(ZineTheme.brandAccent)
                }
                }
            } label: {
                Label {
                    Text("Search")
                } icon: {
                    Image(uiImage: UIImage(
                        systemName: "magnifyingglass",
                        withConfiguration: UIImage.SymbolConfiguration(weight: .medium)
                    )!)
                    .renderingMode(.template)
                }
            }
        }
        .zineTabShellChrome()
        .onChange(of: isReaderImmersive) { _, immersive in
            if immersive {
                libraryVisibilityBeforeReading = libraryVisibility
                libraryVisibility = .detailOnly
            } else {
                libraryVisibility = libraryVisibilityBeforeReading
            }
        }
    }

    /// The older Home's shell bar items: Add bookmark over Library and Settings over Home.
    @ToolbarContentBuilder
    private var legacyShellToolbar: some ToolbarContent {
        if selectedTab == .library && navigationPath.isEmpty && !isReaderImmersive
            && libraryColumn == .sidebar && libraryVisibility != .detailOnly {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingAddBookmark = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(ZineTheme.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Add bookmark")
                .accessibilityIdentifier("library-add-bookmark")
            }
        }
        // New Home has its own Settings button at the end of its filter row.
        if selectedTab == .home && navigationPath.isEmpty && !usesNextHome {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ActionRowHaptics.play()
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(ZineTheme.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("home-settings-button")
            }
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { newTab in
                // Only the tab bar writes through this binding, so every tab tap is felt.
                ActionRowHaptics.play()
                // The search field is in the sidebar, so a tap on Search always shows it.
                if newTab == .search { libraryVisibility = .doubleColumn }
                if newTab == selectedTab {
                    handleTabReselection(newTab)
                } else {
                    selectedTab = newTab
                    if newTab == .search { searchTabReselection += 1 }
                }
            }
        )
    }

    /// Home on the new API, in its own stack inside the tab (as Library keeps its detail stack).
    /// Everything opened from it (the bookmark page, Settings from the round button at the end of
    /// its filter row, their sub-pages) is pushed on this stack's path (see `push`). A card zooms into the bookmark page, full screen over the tab bar
    /// on a phone and beside it on an opened Duo. Both bars are hidden over Home's cards.
    private var nextHome: some View {
        NavigationStack(path: $nextHomePath) {
            NextHomeView(
                client: nextClient,
                cache: NextHomeCache.shared(for: Self.cacheID(userID: userID, configuration: configuration)),
                transition: navigationTransition,
                openBookmark: usesNextBookmark ? openNextBookmark : nil,
                openSettings: openSettings,
                tabReselection: homeTabReselection
            )
            .toolbarVisibility(.hidden, for: .navigationBar)
            .zineTabStackRoot()
            .transform { shellDestinations($0) }
        }
        // Its pages cover the tab bar on a phone and sit beside it on an opened Duo.
        .environment(\.zineTabStackPageTabBar, pushesBookmarkOnHomeStack ? .automatic : .hidden)
    }

    /// The Inbox on the new API (with new Home on): one chronological list, in its own stack
    /// inside the tab. A row's bookmark page is pushed on this stack; on a wide screen held
    /// sideways it sits beside the list instead, in a stack of its own.
    private var nextInbox: some View {
        NavigationStack(path: $navigationPath) {
            NextInboxView(
                client: nextClient,
                tabReselection: inboxTabReselection,
                onContentChanged: markBookmarkContentChanged
            ) { item in
                NavigationStack {
                    NextBookmarkView(
                        itemID: item.id, item: item, isPreview: true, client: nextClient, cache: nextItemCache,
                        origin: NextOpenContext(surface: "inbox", section: "Inbox"))
                        .transform { shellDestinations($0) }
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .zineTabStackRoot()
            .transform { shellDestinations($0) }
        }
        .environment(\.zineTabStackPageTabBar, .hidden)
    }

    /// The Library page on the new API, in its own stack inside the tab (as new Home). Creator
    /// pages, shelves and bookmark pages opened from it are pushed on this stack.
    private var nextLibrary: some View {
        NavigationStack(path: $nextLibraryPath) {
            NextLibraryView(client: nextClient, cache: nextItemCache, tabReselection: libraryTabReselection)
                .nextScreen("library")
                .toolbarVisibility(.hidden, for: .navigationBar)
                .zineTabStackRoot()
                .transform { shellDestinations($0) }
        }
        .environment(\.zineTabStackPageTabBar, .hidden)
    }

    /// The People tab on the new API, in its own stack inside the tab (as new Library).
    private var nextPeople: some View {
        NavigationStack(path: $nextPeoplePath) {
            NextPeopleView(client: nextClient, cache: nextItemCache)
                .nextScreen("people")
                .toolbarVisibility(.hidden, for: .navigationBar)
                .zineTabStackRoot()
                .transform { shellDestinations($0) }
        }
        .environment(\.zineTabStackPageTabBar, .hidden)
    }

    /// The Search tab on the new API, in its own stack inside the tab (as new Library).
    private var nextSearch: some View {
        NavigationStack(path: $searchPath) {
            NextSearchView(client: nextClient, cache: nextItemCache, tabReselection: searchTabReselection)
                .toolbarVisibility(.hidden, for: .navigationBar)
                .zineTabStackRoot()
                .transform { shellDestinations($0) }
        }
        .environment(\.zineTabStackPageTabBar, .hidden)
    }

    /// Every pushed page. Declared on the tab view for the shell's path (the older Home) and inside
    /// each tab's own stack with new Home on.
    private func shellDestinations<Content: View>(_ content: Content) -> some View {
        content
            .navigationDestination(for: SettingsEntryRoute.self) { _ in
                AppSettingsView(
                    client: client,
                    nextClient: nextClient,
                    beforeSignOut: {
                        await ZinePush.shared.signOut()
                        ZineAdmin.shared.signOut()
                        NextAPIClient.failureObserver = nil
                        await activityRecorder?.flush()
                    },
                    onSignedOut: {
                        await client.removeOfflineArticleData()
                        await libraryCache.removeAll()
                        NextHomeCache.signOut()
                        NextPeopleCache.signOut()
                        NextTokenCache.reset()
                        let cacheID = Self.cacheID(userID: userID, configuration: configuration)
                        await MainActor.run {
                            NextItemCache.signOut(userID: cacheID)
                            NextBookmarkThreadCache.removeAll()
                        }
                        NextBookmarkTintReader.removeAll()
                    }
                )
                .zinePushedDestinationChrome()
            }
            .navigationDestination(for: HomeNavigationRoute.self) { route in
                homeDestination(for: route)
                    .navigationTransition(
                        .zoom(sourceID: route.sourceID, in: navigationTransition)
                    )
                    .zinePushedDestinationChrome()
            }
            .navigationDestination(for: WidgetBookmarkRoute.self) { route in
                NextBookmarkGate(url: route.bookmark.canonicalUrl) {
                    BookmarkDetailView(
                        bookmark: route.bookmark, client: client,
                        resumesArticleReading: route.bookmark.contentType == .article,
                        onUpdate: { _ in markBookmarkContentChanged() },
                        onBookmarkCommit: { _, _ in markBookmarkContentChanged() },
                        onExternalOpen: handleExternalOpen
                    )
                }
                .zinePushedDestinationChrome()
            }
            .navigationDestination(for: NextBookmarkRoute.self) { route in
                nextBookmarkDestination(for: route)
            }
            .navigationDestination(for: HomeSectionRoute.self) { route in
                homeSectionDestination(for: route)
                    .zinePushedDestinationChrome()
            }
            .navigationDestination(for: Bookmark.self) { bookmark in
                bookmarkDestination(for: bookmark)
                    .navigationTransition(
                        .zoom(sourceID: bookmark.id, in: navigationTransition)
                    )
                    .zinePushedDestinationChrome()
            }
            .navigationDestination(for: SearchCreatorRoute.self) { route in
                CreatorView(
                    creatorId: route.bookmark.creatorId ?? "",
                    fallbackName: route.bookmark.creator,
                    fallbackImageUrl: route.bookmark.creatorImageUrl,
                    fallbackProvider: route.bookmark.provider,
                    client: client,
                    onBookmarkUpdate: { _ in markBookmarkContentChanged() },
                    onBookmarkChange: { _, _, _ in markBookmarkContentChanged() },
                    onExternalOpen: handleExternalOpen
                )
                .zinePushedDestinationChrome()
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                settingsDestination(for: route)
                    .zinePushedDestinationChrome()
            }
    }

    /// The Settings gear, on old Home's bar or at the end of new Home's filter row.
    private func openSettings() {
        push(SettingsEntryRoute.root)
    }

    /// Every push goes on exactly one path: the shown tab's own with new Home on (see
    /// `shellStack`), where the system's Back removes it; the shell's with the older Home.
    private func push<Value: Hashable>(_ value: Value) {
        guard usesNextHome else {
            navigationPath.append(value)
            return
        }
        switch selectedTab {
        case .home: nextHomePath.append(value)
        case .library: nextLibraryPath.append(value)
        case .people: nextPeoplePath.append(value)
        case .search: searchPath.append(value)
        case .inbox: navigationPath.append(value)
        }
    }

    /// Empties a tab's own stack (with new Home on; the shell's otherwise).
    private func resetStack(_ tab: AppTab) {
        guard usesNextHome else {
            navigationPath = NavigationPath()
            return
        }
        switch tab {
        case .home: nextHomePath = NavigationPath()
        case .library: nextLibraryPath = NavigationPath()
        case .people: nextPeoplePath = NavigationPath()
        case .search: searchPath = NavigationPath()
        case .inbox: navigationPath = NavigationPath()
        }
    }

    private func nextBookmarkDestination(for route: NextBookmarkRoute) -> some View {
        NextBookmarkView(
            itemID: route.id, item: route.item, isPreview: route.isPreview, client: nextClient, cache: nextItemCache,
            origin: route.origin)
            .modifier(NextBookmarkZoom(sourceID: route.sourceID, namespace: navigationTransition))
            // Full screen over the tab bar on a phone; beside it on an opened Duo (see `nextHome`).
            .zinePushedDestinationChrome()
    }

    /// An opened Duo keeps the tab bar beside the bookmark page. Fixtures can force it on an iPhone.
    private var pushesBookmarkOnHomeStack: Bool {
        #if DEBUG
        if AppShellFixtureDriver.forcesVerticalFold { return true }
        #endif
        return hasVerticalFold
    }

    /// A card on new Home: the page goes on Home's own path, on a phone and an opened Duo alike
    /// (see `push`), zooming out of the card.
    private func openNextBookmark(_ item: NextCardItem, from source: NextCardSourceID) {
        NextPerf.bookmarkOpened(item.id, preloaded: item.seed != nil)
        nextHomePath.append(NextBookmarkRoute(card: item, sourceID: source))
    }

    /// Item details and "More from" lists kept between bookmark page visits, per user.
    private var nextItemCache: NextItemCache {
        NextItemCache.forUser(Self.cacheID(userID: userID, configuration: configuration))
    }

    private var selectedRootTitle: String {
        switch selectedTab {
        case .home, .library, .people, .inbox:
            ""
        case .search:
            ""
        }
    }

    private var selectedTitleCollapseState: ListTitleCollapseState? {
        switch selectedTab {
        case .home: homeTitleCollapseState
        case .inbox: inboxTitleCollapseState
        case .library, .people: libraryTitleCollapseState
        case .search: searchTitleCollapseState
        }
    }

    private var selectedCompactRootTitle: (title: String, progress: CGFloat)? {
        switch selectedTab {
        case .home:
            // New Home's bar is hidden, with or without a page in its own stack.
            usesNextHome ? nil : ("Home", 0)
        case .inbox:
            ("Inbox", 0)
        case .library:
            usesNextHome ? nil : ("Library", 0)
        case .people:
            nil
        case .search:
            ("Search", 0)
        }
    }

    private var tabNavigationActions: ZineTabNavigationActions {
        ZineTabNavigationActions(
            home: { push($0) },
            homeSection: { route in
                if route == .inbox {
                    selectedTab = .inbox
                } else {
                    push(route)
                }
            },
            bookmark: { bookmark in
                if selectedTab == .library || selectedTab == .search {
                    librarySelection = bookmark
                    libraryColumn = .detail
                } else {
                    push(bookmark)
                }
            },
            settings: { push($0) },
            creator: { push($0) }
        )
    }

    private func handleTabReselection(_ tab: AppTab) {
        switch tab {
        case .home:
            if usesNextHome && !nextHomePath.isEmpty {
                nextHomePath = NavigationPath()
            } else {
                homeTabReselection += 1
            }
        case .inbox:
            if usesNextHome && !navigationPath.isEmpty {
                navigationPath = NavigationPath()
            } else {
                inboxTabReselection += 1
            }
        case .library:
            if usesNextHome && !nextLibraryPath.isEmpty {
                nextLibraryPath = NavigationPath()
            } else {
                libraryTabReselection += 1
            }
        case .people:
            if !nextPeoplePath.isEmpty { nextPeoplePath = NavigationPath() }
        case .search:
            if usesNextHome && !searchPath.isEmpty {
                searchPath = NavigationPath()
            } else {
                searchTabReselection += 1
            }
        }
    }

    private func markHomeChanged() {
        homeRevision += 1
    }

    private func markBookmarkContentChanged() {
        homeRevision += 1
        libraryRevision += 1
    }

    private func homeDestination(for route: HomeNavigationRoute) -> some View {
        NextBookmarkGate(url: route.destination.canonicalURL) {
            legacyHomeDestination(for: route)
        }
    }

    @ViewBuilder
    private func legacyHomeDestination(for route: HomeNavigationRoute) -> some View {
        switch route.destination {
        case .item(let item):
            BookmarkDetailView(
                item: item,
                client: client,
                onUpdate: { _ in markBookmarkContentChanged() },
                onBookmarkCommit: { _, _ in markBookmarkContentChanged() },
                onExternalOpen: { bookmark, item in
                    if let bookmark {
                        handleExternalOpen(bookmark)
                    } else {
                        handleHomeItemExternalOpen(item)
                    }
                }
            )
        case .bookmark(let bookmark):
            BookmarkDetailView(
                bookmark: bookmark,
                client: client,
                onUpdate: { _ in markBookmarkContentChanged() },
                onBookmarkCommit: { _, _ in markBookmarkContentChanged() },
                onExternalOpen: handleExternalOpen
            )
        case .resumeArticle(let item):
            BookmarkDetailView(
                item: item,
                client: client,
                resumesArticleReading: true,
                onUpdate: { _ in markBookmarkContentChanged() },
                onBookmarkCommit: { _, _ in markBookmarkContentChanged() },
                onExternalOpen: { bookmark, item in
                    if let bookmark {
                        handleExternalOpen(bookmark)
                    } else {
                        handleHomeItemExternalOpen(item)
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func homeSectionDestination(for route: HomeSectionRoute) -> some View {
        switch route {
        case .jumpBackIn:
            JumpBackInListView(
                client: client,
                onContentChanged: markBookmarkContentChanged,
                onExternalOpen: handleExternalOpen,
                tabReselection: homeTabReselection
            )
        default:
            HomeSectionListView(
                route: route,
                client: client,
                inboxCache: route == .inbox ? inboxCache : nil,
                initialItems: route == .inbox ? homeStore.inboxPreviewItems : [],
                onItemVisibilityChanged: { id, isVisible in
                    homeStore.setItemVisibility(id: id, isVisible: isVisible)
                },
                onContentChanged: markBookmarkContentChanged,
                onExternalOpen: handleExternalOpen,
                tabReselection: homeTabReselection
            )
        }
    }

    private func navigateCommand(_ name: String, id: String?) async throws {
        switch name {
        case "library.open":
            commandSession.reader = nil
            commandSession.bookmarkID = nil
            guard let queryLibrary = commandSession.queryLibrary else { throw CommandError("library_unavailable") }
            try await queryLibrary(LibraryQuery())
            return
        case "bookmark.open":
            guard let id else { throw CommandError("bookmark_id_required") }
            let bookmark = try await client.getBookmark(id: id)
            commandSession.openReader = nil
            resetStack(selectedTab)
            push(bookmark)
            for _ in 0..<100 {
                if commandSession.bookmarkID == id, commandSession.openReader != nil { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        case "reader.open":
            guard id == commandSession.bookmarkID, let openReader = commandSession.openReader else {
                throw CommandError("open_bookmark_first")
            }
            openReader()
            for _ in 0..<2500 {
                if commandSession.route == "reader", let reader = commandSession.reader {
                    switch reader.phase {
                    case .ready: return
                    case .failed, .unavailable: throw CommandError("reader_unavailable")
                    default: break
                    }
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        default: throw CommandError("unknown_navigation")
        }
        throw CommandError("navigation_timed_out")
    }

    private func bookmarkDestination(for bookmark: Bookmark) -> some View {
        NextBookmarkGate(url: bookmark.canonicalUrl) {
            BookmarkDetailView(
                bookmark: bookmark,
                client: client,
                onUpdate: { _ in markBookmarkContentChanged() },
                onBookmarkChange: { _, _, _ in markBookmarkContentChanged() },
                onExternalOpen: handleExternalOpen
            )
        }
    }

    @ViewBuilder
    private func settingsDestination(for route: SettingsRoute) -> some View {
        switch route {
        case .sources:
            SubscriptionsView(client: client)
        case .following:
            NextSourcesView(client: nextClient)
        case .imports:
            LibraryImportsView(client: nextClient)
        case .zines:
            NextZinesView(client: nextClient, cache: nextItemCache)
        case .appearance:
            AppearanceSettingsView()
        case .stats:
            if admin.isAdmin { NextStatsView(client: nextClient) }
        case .status:
            if admin.isAdmin { NextStatusView(client: nextClient) }
        }
    }

    private func handleExternalOpen(_ bookmark: Bookmark) {
        // Rereading finished content is still real activity. Keep Home promotion limited
        // to unfinished bookmarks while recording every explicit owned open.
        if bookmark.state != "BOOKMARKED" || bookmark.isFinished {
            Task { try? await client.markOpened(id: bookmark.id) }
            return
        }

        let openedAt = Date()
        externalOpenEvent = ExternalBookmarkOpenEvent(
            bookmark: bookmark,
            openedAt: openedAt,
            change: .promote
        )

        Task {
            await persistExternalOpen(bookmark, openedAt: openedAt)
        }
    }

    /// An open on the new screens. It is recorded with the new API, whose "recently opened" the
    /// home screen widget shows while new Home is on, and the widget is republished at once. It is
    /// also sent to the previous app's API by link, for its Jump Back In when new Home is off. The
    /// open usually sends Zine to the background (YouTube, Spotify, X, Podcasts), so the requests
    /// run under a background task.
    /// A cold launch's session, failed requests and crash reports from now on, then what is waiting
    /// sent now and every 30 seconds while the view is up.
    private func runActivity() async {
        if !sessionStarted {
            sessionStarted = true
            recordSessionStart()
        }
        let log = NextActivityLog(recorder: activityRecorder)
        if log.isActive {
            let reporter = NextFailureReporter(log: log)
            NextAPIClient.failureObserver = { reporter.report($0) }
            NextDiagnosticsUpload.send(summary: ZineDiagnostics.summary()) { log.record($0) }
        }
        await activityRecorder?.flush()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            // MetricKit delivers yesterday's reports some time after launch.
            if log.isActive { NextDiagnosticsUpload.send(summary: ZineDiagnostics.summary()) { log.record($0) } }
            await activityRecorder?.flush()
        }
    }

    /// Leaving: how long the app was in front, then what is waiting goes. Coming back after 30
    /// minutes away: a new session.
    private func activityPhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            guard leftAt == nil else { return }
            leftAt = Date()
            let seconds = max(0, Date().timeIntervalSince(activeSince).rounded())
            NextActivityLog(recorder: activityRecorder).record(NextActivityEvent(
                .appBackgrounded, props: ["foregroundSeconds": .number(seconds)]))
            flushActivityInBackground()
        case .active:
            guard let away = leftAt else { return }
            activeSince = Date()
            if NextActivity.startsSession(leftAt: away, now: Date()) { recordSessionStart() }
            leftAt = nil
        default:
            break
        }
    }

    /// `session_started`, with the screen it starts on and which app and device this is.
    private func recordSessionStart() {
        let surface: String = switch selectedTab {
        case .home: "home"
        case .library: "library"
        case .people: "people"
        case .inbox: "inbox"
        case .search: "search"
        }
        activeSince = Date()
        NextActivityLog(recorder: activityRecorder).record(
            NextActivityEvent(.sessionStarted, surface: sourcesPresentation != nil && usesNextHome ? "welcome" : surface,
                              props: NextAppInfo.props))
    }

    /// Leaving the app: what is waiting goes now, under a background task, as an open does.
    private func flushActivityInBackground() {
        guard let activityRecorder else { return }
        let background = BackgroundTaskAssertion(name: "Send activity")
        Task {
            defer { background.end() }
            await activityRecorder.flush()
        }
    }

    private func recordNextOpen(_ item: NextItem, context: NextOpenContext) {
        let urls = NextOpenRecorder.urls(for: item)
        let openedAt = Date()
        let interactionID = UUID().uuidString
        let background = BackgroundTaskAssertion(name: "Record open")
        Task {
            defer { background.end() }
            for attempt in 0..<2 {
                do {
                    try await nextClient.recordOpen(itemID: item.id, context: context)
                    await publishNextWidget()
                    break
                } catch is CancellationError {
                    return
                } catch {
                    guard attempt == 0 else { break }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            // The previous app's API is still production in a build on a local copy, so that open
            // stays out of it.
            guard !urls.isEmpty, configuration.nextAPILocalToken == nil else { return }
            for attempt in 0..<2 {
                do {
                    let bookmark = try await client.markOpened(urls: urls, interactionID: interactionID)
                    if bookmark.state == "BOOKMARKED", !bookmark.isFinished {
                        externalOpenEvent = ExternalBookmarkOpenEvent(
                            bookmark: bookmark, openedAt: openedAt, change: .promote)
                    }
                    homeRevision += 1
                    return
                } catch is CancellationError {
                    return
                } catch let APIError.server(status, _, _) where status == 404 {
                    // Only in Zine Next; the new API above already has the open.
                    return
                } catch {
                    guard attempt == 0 else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    /// With new Home on, the widget shows the new API's recently opened items; the older Home's
    /// Jump Back In only knows opens of items the previous app has as saves.
    private func publishNextWidget() async {
        let scope = JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL)
        // Taps first, so the list comes back in their order.
        await sendWidgetOpens(scope)
        guard usesNextHome, let items = try? await nextClient.recentlyOpened(limit: 6) else { return }
        var widgetItems: [JumpBackInWidgetItem] = []
        for item in items {
            var widgetItem = JumpBackInWidgetItem(next: item)
            if let link = await chosenPodcastLink(for: item) { widgetItem.link = link }
            widgetItems.append(widgetItem)
        }
        guard !Task.isCancelled else { return }
        await JumpBackInWidgetPublisher.shared.publish(widgetItems: widgetItems, scope: scope)
    }

    /// Sends the taps the widget made while Zine was not running. One that can't be sent now waits
    /// for the next time; one the server refuses (the item is gone) is dropped.
    private func sendWidgetOpens(_ scope: JumpBackInWidgetScope) async {
        let outbox = WidgetOpenOutbox()
        let opens = outbox.pending(for: scope)
        guard !opens.isEmpty else { return }
        // Zine may be on its way to the background, having just passed a tap on.
        let background = BackgroundTaskAssertion(name: "Send widget opens")
        defer { background.end() }
        for open in opens {
            do {
                try await nextClient.recordOpen(itemID: open.bookmarkID, context: NextOpenContext(open))
                // Opening a waiting book in Kindle starts it, as on the bookmark page.
                if NextKindle.opens(open.link), let book = try? await nextClient.item(id: open.bookmarkID),
                   NextReadingState.of(book) == .want {
                    try? await nextClient.setReading(itemID: book.id, .reading)
                }
            } catch {
                if NextActivityRecorder.disposition(of: error) == .keep { return }
            }
            outbox.remove(open)
        }
    }

    /// A followed show's episode in the podcast app picked in Settings, as the bookmark page's Open
    /// button finds it. Looked up once per episode and app while Zine runs.
    private func chosenPodcastLink(for item: NextItem) async -> URL? {
        guard let player = NextPodcastApp.chosen(), let title = item.content.title,
              let url = URL(string: item.content.url),
              NextPodcastApp.shouldRedirect(url: url, type: item.content.type, platform: item.content.platform)
        else { return nil }
        let key = "\(player.rawValue) \(item.id)"
        if let known = widgetPodcastLinks[key] { return known }
        let link = await NextPodcastApp.destination(
            for: player, title: title, show: item.content.creator?.name,
            durationSeconds: item.content.durationSeconds)
        if let link { widgetPodcastLinks[key] = link }
        return link
    }

    private func handleHomeItemExternalOpen(_ item: HomeItem) {
        Task {
            await persistHomeItemExternalOpen(item)
        }
    }

    private func persistHomeItemExternalOpen(_ item: HomeItem) async {
        let interactionID = UUID().uuidString
        do {
            try await client.markOpened(id: item.id, interactionID: interactionID)
        } catch is CancellationError {
            return
        } catch {
            do {
                try await Task.sleep(for: .milliseconds(500))
                try await client.markOpened(id: item.id, interactionID: interactionID)
            } catch is CancellationError {
                return
            } catch {
                guard !error.isRetryableOfflineMutationFailure else { return }
                externalOpenError = "Zine couldn’t save that open after retrying."
                return
            }
        }

        homeRevision += 1
    }

    private func persistExternalOpen(_ bookmark: Bookmark, openedAt: Date) async {
        let interactionID = UUID().uuidString
        do {
            try await client.markOpened(id: bookmark.id, interactionID: interactionID)
        } catch is CancellationError {
            return
        } catch {
            do {
                try await Task.sleep(for: .milliseconds(500))
                try await client.markOpened(id: bookmark.id, interactionID: interactionID)
            } catch is CancellationError {
                return
            } catch {
                externalOpenEvent = ExternalBookmarkOpenEvent(
                    bookmark: bookmark,
                    openedAt: openedAt,
                    change: .rollback
                )
                guard !error.isRetryableOfflineMutationFailure else { return }
                externalOpenError = "Zine couldn’t save that open after retrying. Your Home screen has been restored."
                return
            }
        }

        homeRevision += 1
    }
}

private extension View {
    func transform<Result: View>(_ body: (Self) -> Result) -> Result { body(self) }
}

/// The new bookmark page zooms out of the Home card that opened it; without a card it is a plain push.
private struct NextBookmarkZoom: ViewModifier {
    let sourceID: NextCardSourceID?
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if let sourceID {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

struct ConfigurationRequiredView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Clerk configuration required", systemImage: "key")
        } description: {
            Text("Copy Configuration/Local.xcconfig.example to Local.xcconfig and add Zine’s Clerk publishable key.")
        }
    }
}

/// One dependency graph for the lifetime of the authenticated SwiftUI identity.
/// View reconstruction must not pair retained stores with a newly created client.
@MainActor
final class AuthenticatedAppSession {
    let client: APIClient
    let inboxCache: InboxCache
    let libraryCache: LibraryCache
    let homeStore: HomeStore
    let commandSession: NativeCommandSession
    let offlineLibrarySynchronizer: OfflineLibrarySynchronizer

    init(baseURL: URL, userID: String, tokenProvider: @escaping APIClient.TokenProvider,
         transport: URLSession = .shared, baseDirectory: URL? = nil) {
        let client = APIClient(
            baseURL: baseURL, tokenProvider: tokenProvider, session: transport,
            articleBodyCache: ArticleBodyCache(userID: userID, baseDirectory: baseDirectory),
            bookmarkMutationOutbox: OfflineBookmarkMutationOutbox(userID: userID, baseDirectory: baseDirectory)
        )
        self.client = client
        inboxCache = InboxCache(userID: userID, baseDirectory: baseDirectory)
        libraryCache = LibraryCache(userID: userID, baseDirectory: baseDirectory)
        homeStore = HomeStore(client: client, cache: HomeCache(userID: userID, baseDirectory: baseDirectory))
        commandSession = NativeCommandSession(client: client)
        offlineLibrarySynchronizer = OfflineLibrarySynchronizer(client: client, libraryCache: libraryCache)
    }
}

/// Keeps the app running for a short request after it moves to the background, as an open in
/// YouTube or Spotify does. Ends once, from either the work or the system's expiry.
@MainActor
private final class BackgroundTaskAssertion {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private struct NextWidgetRefresh: Equatable {
    let usesNextHome: Bool
    let revision: Int
}
