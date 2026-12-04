import ClerkKit
import ClerkKitUI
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
    var homeLabCollection: ((HomeLabCollectionRoute) -> Void)?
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
    @State private var showsWidgetAppearance = false

    var body: some View {
        Group {
            if let user = clerk.user {
                AuthenticatedAppView(
                    configuration: configuration,
                    pendingBookmarkLink: $pendingBookmarkLink,
                    userID: user.id,
                    userCreatedAt: user.createdAt,
                    userEmail: user.primaryEmailAddress?.emailAddress,
                    pendingWidgetURL: $pendingWidgetURL
                )
                .id("\(user.id)-\(user.primaryEmailAddress?.emailAddress ?? "")-\(configuration.apiBaseURL.absoluteString)")
            } else {
                ZineAuthEntryView()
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
                            Button("Done") { showsWidgetAppearance = false }
                        }
                    }
            }
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL, let bookmarkID = BookmarkLink.bookmarkID(from: url) {
                showsWidgetAppearance = false
                pendingWidgetURL = nil
                pendingBookmarkLink = BookmarkLinkRequest(bookmarkID: bookmarkID)
            }
        }
        .onOpenURL { url in
            if let bookmarkID = BookmarkLink.bookmarkID(from: url) {
                showsWidgetAppearance = false
                pendingWidgetURL = nil
                pendingBookmarkLink = BookmarkLinkRequest(bookmarkID: bookmarkID)
            } else if url.absoluteString == "zine://widget/appearance" {
                pendingBookmarkLink = nil
                pendingWidgetURL = nil
                showsWidgetAppearance = true
            } else if JumpBackInWidgetLink(url: url) != nil || url.absoluteString == "zine://widget/home" {
                showsWidgetAppearance = false
                pendingBookmarkLink = nil
                pendingWidgetURL = url
            } else {
                Task { try? await Clerk.shared.handle(url) }
            }
        }
    }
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
        case homeLab
        case library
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
    @State private var libraryVisibility = NavigationSplitViewVisibility.automatic
    @State private var libraryVisibilityBeforeReading = NavigationSplitViewVisibility.automatic
    @State private var immersiveReaders: Set<UUID> = []
    @State private var search = ""
    @State private var searchTabReselection = 0
    @State private var selectedTab = AppTab.home
    @State private var navigationPath = NavigationPath()
    @State private var homeLabTabReselection = 0
    @State private var homeTabReselection = 0
    @State private var inboxTabReselection = 0
    @State private var inboxTitleCollapseState = ListTitleCollapseState()
    @State private var libraryTabReselection = 0
    @State private var homeTitleCollapseState = ListTitleCollapseState()
    @State private var homeLabTitleCollapseState = ListTitleCollapseState()
    @State private var libraryTitleCollapseState = ListTitleCollapseState()
    @State private var searchTitleCollapseState = ListTitleCollapseState()
    @State private var homeRevision = 0
    @State private var libraryRevision = 0
    @State private var offlineSyncRevision = 0
    @State private var externalOpenEvent: ExternalBookmarkOpenEvent?
    @State private var externalOpenError: String?
    @Namespace private var navigationTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// An opened iPhone Duo: its fold runs top to bottom and the tab bar sits on the right.
    @State private var hasVerticalFold = false
    /// The new bookmark page shown inside the Home tab rather than pushed, so the tab bar stays
    /// beside it on an opened Duo. Nil while Home shows its cards.
    @State private var inlineNextBookmark: NextBookmarkRoute?

    init(configuration: AppConfiguration, pendingBookmarkLink: Binding<BookmarkLinkRequest?> = .constant(nil), userID: String, userCreatedAt: Date, userEmail: String?, initialSession: AuthenticatedAppSession? = nil, pendingWidgetURL: Binding<URL?> = .constant(nil)) {
        self.configuration = configuration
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
        nextClient = NextAPIClient(
            baseURL: configuration.nextAPIBaseURL,
            tokenProvider: { @MainActor in
                if let localToken { return localToken }
                guard let token = try await Clerk.shared.auth.getToken() else {
                    throw NextAPIError.missingSession
                }
                return token
            }
        )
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
            ChooseSourcesView(client: client, configuration: configuration) {
                if sourcesPresentation == .firstUse {
                    SourcesOnboardingProgress.markCompleted(userID: userID)
                }
                self.sourcesPresentation = nil
            }
        } else {
            appShell
        }
    }

    private var isReaderImmersive: Bool { !immersiveReaders.isEmpty }

    private var usesLibraryBrowser: Bool {
        selectedTab == .library || selectedTab == .search
    }

    private var appShell: some View {
        GeometryReader { geometry in
            tabStack
                .environment(\.articleReaderWindowIsPortrait, geometry.size.height >= geometry.size.width)
                .onChange(of: NextHomeLayout.verticalFold(division: geometry.zineDivision) != nil, initial: true) {
                    hasVerticalFold = $1
                }
        }
        .environment(\.nativeCommandSession, commandSession)
        .environment(\.nextAPIClient, nextClient)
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
        NavigationStack(path: $navigationPath) {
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

                Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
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

                Tab("Home Lab", systemImage: "flask", value: AppTab.homeLab) {
                    HomeView(
                        client: client, store: homeStore, density: .compact,
                        title: "Home Lab", usesComposition: true,
                        onContentChanged: markBookmarkContentChanged,
                        onExternalOpen: handleExternalOpen,
                        onHomeItemExternalOpen: handleHomeItemExternalOpen,
                        tabReselection: homeLabTabReselection,
                        transitionNamespace: navigationTransition,
                        registersNavigationDestinations: false,
                        titleCollapseState: homeLabTitleCollapseState
                    )
                    .tint(ZineTheme.brandAccent)
                }

                Tab(value: AppTab.search) {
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
                    }
                    .tint(ZineTheme.brandAccent)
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

                Tab("Inbox", systemImage: "tray", value: AppTab.inbox) {
                    HomeSectionListView(
                        route: .inbox,
                        client: client,
                        inboxCache: inboxCache,
                        initialItems: homeStore.inboxPreviewItems,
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
            .zineTabShellChrome()
            .navigationTitle(selectedRootTitle)
            .navigationBarTitleDisplayMode(.inline)
            .zineRootNavigationChrome(
                compactTitle: usesLibraryBrowser ? nil : selectedCompactRootTitle?.title,
                collapseProgress: selectedCompactRootTitle?.progress ?? 0,
                collapseState: selectedTitleCollapseState
            )
            .toolbarVisibility(isReaderImmersive ? .hidden : .visible, for: .navigationBar)
            .onChange(of: isReaderImmersive) { _, immersive in
                if immersive {
                    libraryVisibilityBeforeReading = libraryVisibility
                    libraryVisibility = .detailOnly
                } else {
                    libraryVisibility = libraryVisibilityBeforeReading
                }
            }
            .toolbar {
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
                if selectedTab == .home && navigationPath.isEmpty && inlineNextBookmark != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        // A toolbar button keeps the bar's own look, so its feedback comes with the tap.
                        Button {
                            ActionRowHaptics.play()
                            closeInlineNextBookmark()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 20, weight: .medium))
                                // The page beneath may be dark in either appearance (page colour),
                                // so follow the bar's colour scheme rather than the app theme.
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Back")
                        .accessibilityIdentifier("next-bookmark-inline-back")
                    }
                }
                if selectedTab == .home && navigationPath.isEmpty && inlineNextBookmark == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            navigationPath.append(SettingsEntryRoute.root)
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
            .environment(\.zineTabNavigationActions, tabNavigationActions)
            .navigationDestination(for: SettingsEntryRoute.self) { _ in
                AppSettingsView(
                    client: client,
                    onSignedOut: {
                        await client.removeOfflineArticleData()
                        await libraryCache.removeAll()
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
                NextBookmarkView(itemID: route.id, item: route.item, client: nextClient)
                    .modifier(NextBookmarkZoom(sourceID: route.sourceID, namespace: navigationTransition))
                    .zinePushedDestinationChrome()
            }
            .navigationDestination(for: HomeSectionRoute.self) { route in
                homeSectionDestination(for: route)
                    .zinePushedDestinationChrome()
            }
            .navigationDestination(for: HomeLabCollectionRoute.self) { route in
                HomeLabCollectionView(route: route, store: homeStore, transitionNamespace: navigationTransition)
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
        .environment(\.nativeCommandSession, commandSession)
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
            do {
                // Resolve through the signed-in API; links never bypass ownership checks.
                let bookmark = try await client.getBookmark(id: request.bookmarkID)
                try Task.checkCancellation()
                guard pendingBookmarkLink?.id == request.id else { return }
                navigationPath = NavigationPath()
                selectedTab = .library
                navigationPath.append(bookmark)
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
                navigationPath = NavigationPath()
                selectedTab = target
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
            #if DEBUG && targetEnvironment(simulator)
            if let bridge = SimulatorCommandBridge(session: commandSession) { await bridge.run() }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .zineBookmarkSaved)) { _ in
            markBookmarkContentChanged()
        }
        .task(id: homeStore.widgetItems) {
            guard let items = homeStore.widgetItems else { return }
            let scope = JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL)
            await JumpBackInWidgetPublisher.shared.publish(items, scope: scope)
        }
        .task(id: pendingWidgetURL) {
            guard let url = pendingWidgetURL else { return }
            defer { if pendingWidgetURL == url { pendingWidgetURL = nil } }
            if url.absoluteString == "zine://widget/home" {
                navigationPath = NavigationPath()
                inlineNextBookmark = nil
                selectedTab = .home
                return
            }
            guard let link = JumpBackInWidgetLink(url: url) else { return }
            guard link.scope == JumpBackInWidgetScope(userID: userID, apiBaseURL: configuration.apiBaseURL) else {
                widgetOpenError = "Open this bookmark with the Zine account that added the widget."
                return
            }
            do {
                let bookmark = try await client.getBookmark(id: link.bookmarkID)
                try Task.checkCancellation()
                navigationPath = NavigationPath()
                selectedTab = .home
                navigationPath.append(WidgetBookmarkRoute(bookmark: bookmark))
            } catch is CancellationError {
                // A newer widget tap or sign-out superseded this request.
            } catch {
                widgetOpenError = "This bookmark couldn’t be opened. Check your connection and try again in Zine."
            }
        }
        .task(id: homeRevision) {
            await homeStore.reload()
        }
        .task(id: offlineSyncRevision) {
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
        .onChange(of: selectedTab) {
            // Leaving Home, by tap or by a link, closes a page shown inside it.
            inlineNextBookmark = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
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

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { newTab in
                if newTab == selectedTab {
                    handleTabReselection(newTab)
                } else {
                    selectedTab = newTab
                    if newTab == .search { searchTabReselection += 1 }
                }
            }
        )
    }

    /// Home on the new API. A card zooms into the bookmark page as a full-screen push; on an
    /// opened Duo the page shows here instead, over Home (kept alive so its scroll position
    /// survives), and the tab bar stays where it is.
    private var nextHome: some View {
        ZStack {
            NextHomeView(
                client: nextClient,
                transition: navigationTransition,
                openBookmark: usesNextBookmark ? openNextBookmark : nil
            )
            .allowsHitTesting(inlineNextBookmark == nil)
            .accessibilityHidden(inlineNextBookmark != nil)

            if let route = inlineNextBookmark {
                NextBookmarkView(itemID: route.id, item: route.item, client: nextClient)
                    .id(route)
                    .transition(reduceMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: inlineNextBookmark)
    }

    private func openNextBookmark(_ item: NextCardItem, from source: NextCardSourceID) {
        let route = NextBookmarkRoute(id: item.id, sourceID: source)
        // Once open inline the page stays inline, even if the Duo is closed meanwhile; only the
        // next card decides afresh, so the page is never lost or shown twice.
        if hasVerticalFold {
            inlineNextBookmark = route
        } else {
            navigationPath.append(route)
        }
    }

    private func closeInlineNextBookmark() {
        inlineNextBookmark = nil
    }

    private var selectedRootTitle: String {
        switch selectedTab {
        case .home, .homeLab, .library, .inbox:
            ""
        case .search:
            ""
        }
    }

    private var selectedTitleCollapseState: ListTitleCollapseState? {
        switch selectedTab {
        case .homeLab: homeLabTitleCollapseState
        case .home: homeTitleCollapseState
        case .inbox: inboxTitleCollapseState
        case .library: libraryTitleCollapseState
        case .search: searchTitleCollapseState
        }
    }

    private var selectedCompactRootTitle: (title: String, progress: CGFloat)? {
        switch selectedTab {
        case .homeLab:
            ("Home Lab", 0)
        case .home:
            // The bookmark page inside Home has no root title over it.
            inlineNextBookmark == nil ? ("Home", 0) : nil
        case .inbox:
            ("Inbox", 0)
        case .library:
            ("Library", 0)
        case .search:
            ("Search", 0)
        }
    }

    private var tabNavigationActions: ZineTabNavigationActions {
        ZineTabNavigationActions(
            home: { navigationPath.append($0) },
            homeSection: { route in
                if route == .inbox {
                    selectedTab = .inbox
                } else {
                    navigationPath.append(route)
                }
            },
            homeLabCollection: { navigationPath.append($0) },
            bookmark: { bookmark in
                if selectedTab == .library || selectedTab == .search {
                    librarySelection = bookmark
                    libraryColumn = .detail
                } else {
                    navigationPath.append(bookmark)
                }
            },
            settings: { navigationPath.append($0) },
            creator: { navigationPath.append($0) }
        )
    }

    private func handleTabReselection(_ tab: AppTab) {
        switch tab {
        case .homeLab:
            homeLabTabReselection += 1
        case .home:
            if inlineNextBookmark != nil {
                closeInlineNextBookmark()
            } else {
                homeTabReselection += 1
            }
        case .inbox:
            inboxTabReselection += 1
        case .library:
            libraryTabReselection += 1
        case .search:
            searchTabReselection += 1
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
            navigationPath = NavigationPath()
            navigationPath.append(bookmark)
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
        case .appearance:
            AppearanceSettingsView()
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
