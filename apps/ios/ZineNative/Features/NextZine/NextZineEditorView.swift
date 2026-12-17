import ClerkKit
import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// Making a zine: the zine as its readers will see it, laid out like Home (a big card with rows
/// beside it, or a rail of tiles, under each section's heading), with controls to edit it in place.
/// Every change is saved to the draft as it is made. Publish freezes a copy; the share sheet then
/// sends a one-time personal link to one person, or the reusable public link.
struct NextZineEditorView: View {
    let id: String
    let client: NextAPIClient
    let cache: NextItemCache?
    /// The zine changed (title, items, published): the Library reads its Zines again.
    let changed: () -> Void

    @State private var phase: Phase = .loading
    @State private var title: String
    @State private var intro = ""
    @State private var sections: [NextZineSection] = []
    @State private var cards: [String: NextHomeCard] = [:]
    @State private var published: NextZineSummary.Published?
    @State private var hasUnpublishedChanges = false
    @State private var saveTask: Task<Void, Never>?
    @State private var saveFailed = false

    @State private var picking: PickTarget?
    @State private var openItem: NextCardItem?
    @State private var prompt: Prompt?
    @State private var promptText = ""
    @State private var showsShare = false
    @State private var shareItem: NextZineShareItem?
    @State private var isWorking = false
    @State private var failure: String?
    @State private var confirmsDelete = false
    @State private var confirmsUnpublish = false
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case loading, loaded
        case failed(String)
    }

    /// Where picked items go: a section, or a new one.
    private struct PickTarget: Identifiable {
        let sectionID: String?
        var id: String { sectionID ?? "new" }
    }

    /// A one-line question: a section's name, or a note on an item.
    private enum Prompt: Equatable {
        case newSection
        case rename(String)
        case note(String)

        var title: String {
            switch self {
            case .newSection: "New section"
            case .rename: "Rename section"
            case .note: "Your note"
            }
        }

        var placeholder: String {
            switch self {
            case .newSection, .rename: "Section name"
            case .note: "Why it's worth their time"
            }
        }
    }

    init(id: String, title: String = "", client: NextAPIClient, cache: NextItemCache?, changed: @escaping () -> Void = {}) {
        self.id = id
        self.client = client
        self.cache = cache
        self.changed = changed
        _title = State(initialValue: title)
    }

    private var author: String? {
        NextZineText.authorName(first: Clerk.shared.user?.firstName, last: Clerk.shared.user?.lastName)
    }

    private var itemCount: Int { sections.reduce(0) { $0 + $1.items.count } }

    var body: some View {
        GeometryReader { proxy in
            let layout = NextHomeLayout(pageWidth: proxy.size.width)
            ScrollView {
                content(layout)
                    .padding(.horizontal, layout.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Ember.canvas.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if phase == .loaded { bottomBar }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if published != nil {
                        Button("Unpublish", systemImage: "eye.slash") { confirmsUnpublish = true }
                    }
                    Button("Delete zine", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        .zinePushedDestinationChrome()
        .navigationDestination(item: $openItem) { item in
            NextBookmarkView(itemID: item.id, client: client, cache: cache)
                .zineTabStackPage()
        }
        .sheet(item: $picking) { target in
            NextZinePickerView(
                client: client, excluded: Set(sections.flatMap { $0.items.map(\.itemId) })
            ) { items in
                add(items, to: target.sectionID)
            }
        }
        .sheet(item: $shareItem) { item in
            NextZineActivityView(item: item)
                .presentationDetents([.medium, .large])
        }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField(prompt?.placeholder ?? "", text: $promptText)
            Button("Cancel", role: .cancel) { prompt = nil }
            Button("Done") { answer() }
        }
        .confirmationDialog(shareTitle, isPresented: $showsShare, titleVisibility: .visible) {
            Button("Send to one person") { sendPersonal() }
            Button(published?.slug == nil ? "Make a public link" : "Share the public link") { sharePublic() }
            if hasUnpublishedChanges {
                Button("Publish your changes") { publish(thenShare: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A personal link works once: whoever opens it joins your circle. A public link can be passed around.")
        }
        .confirmationDialog("Delete this zine?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete zine", role: .destructive) { deleteZine() }
        } message: {
            Text("Its links stop working. Your saves stay in your library.")
        }
        .confirmationDialog("Unpublish this zine?", isPresented: $confirmsUnpublish, titleVisibility: .visible) {
            Button("Unpublish", role: .destructive) { unpublish() }
        } message: {
            Text("Every link you've sent stops working. Your draft stays here.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .task { await load() }
        .onDisappear { changed() }
    }

    // MARK: Page

    @ViewBuilder
    private func content(_ layout: NextHomeLayout) -> some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        case let .failed(message):
            VStack(spacing: 14) {
                Text("This zine didn't load. \(message)")
                    .font(.system(size: 15))
                    .foregroundStyle(Ember.muted)
                    .multilineTextAlignment(.center)
                NextBookmarkOutlineButton(title: "Try again", palette: NextLibraryStyle.palette) {
                    Task { await load() }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        case .loaded:
            LazyVStack(alignment: .leading, spacing: layout.blockGap) {
                header
                ForEach(sections) { section in
                    sectionView(section, layout: layout)
                }
                if sections.isEmpty { startHint }
                if saveFailed {
                    Text("Your last change didn't save. It will try again with the next one.")
                        .font(.system(size: 14))
                        .foregroundStyle(Ember.accentText)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(statusLine)
                .font(.system(size: 13, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(published == nil ? Ember.muted : Ember.accentText)
            TextField("Name your zine", text: $title, axis: .vertical)
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.04 * 34)
                .foregroundStyle(Ember.ink)
                .submitLabel(.done)
                .onChange(of: title) { scheduleSave(after: .milliseconds(700)) }
                .accessibilityIdentifier("zine-title")
            TextField("A line on what's inside", text: $intro, axis: .vertical)
                .font(.system(size: 17))
                .foregroundStyle(Ember.muted)
                .onChange(of: intro) { scheduleSave(after: .milliseconds(700)) }
                .accessibilityIdentifier("zine-intro")
            if let author {
                Text("By \(author)")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Ember.muted)
            }
        }
        .padding(.bottom, 4)
    }

    private var statusLine: String {
        guard published != nil else { return "Draft" }
        return hasUnpublishedChanges ? "Published · changes not sent yet" : "Published"
    }

    private var startHint: some View {
        Button { picking = PickTarget(sectionID: nil) } label: {
            emptyCard(text: "Add your first saves. They'll be laid out like Home.")
        }
        .buttonStyle(.nextBookmark)
    }

    @ViewBuilder
    private func sectionView(_ section: NextZineSection, layout: NextHomeLayout) -> some View {
        let feed = NextZineFeed.Section(
            id: section.id, title: section.title, layout: section.layout,
            cards: section.items.compactMap { entry in
                cards[entry.itemId].flatMap { NextZineFeed.card($0, note: entry.note, author: author) }
            })
        if feed.cards.isEmpty {
            VStack(alignment: .leading, spacing: NextHomeElementsView<EmptyView, EmptyView>.headingGap) {
                HStack(spacing: 12) {
                    Text(section.title)
                        .font(.system(size: layout.pageWidth <= 520 ? 22 : 26, weight: .bold))
                        .foregroundStyle(Ember.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    sectionMenu(section.id)
                }
                Button { picking = PickTarget(sectionID: section.id) } label: {
                    emptyCard(text: "Add saves to this section")
                }
                .buttonStyle(.nextBookmark)
            }
        } else {
            NextHomeElementsView(
                elements: NextZineFeed.elements([feed]), layout: layout, transition: nil, page: .all,
                open: { item, _ in openItem = item },
                cardAccessory: { item in cardMenu(item.id) },
                headingAccessory: { elementID in
                    if let sectionID = NextZineFeed.sectionID(elementID) { sectionMenu(sectionID) }
                })
        }
    }

    private func emptyCard(text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 16, weight: .semibold))
            Text(text).font(.system(size: 15, weight: .medium))
        }
        .foregroundStyle(Ember.muted)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background {
            RoundedRectangle(cornerRadius: ZineNextTokens.Radius.media)
                .strokeBorder(Ember.outline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .contentShape(.rect)
    }

    // MARK: Menus

    private func sectionMenu(_ sectionID: String) -> some View {
        let index = sections.firstIndex { $0.id == sectionID }
        return Menu {
            Button("Add from Library", systemImage: "plus") { picking = PickTarget(sectionID: sectionID) }
            Button("Rename", systemImage: "pencil") {
                promptText = index.map { sections[$0].title } ?? ""
                prompt = .rename(sectionID)
            }
            if let index {
                Picker("Layout", selection: Binding(
                    get: { sections[index].layout },
                    set: { value in edit { $0[index].layout = value } })
                ) {
                    Label("Big card and rows", systemImage: "rectangle.split.2x1").tag(NextZineSection.Layout.lead)
                    Label("Rail of tiles", systemImage: "rectangle.split.3x1").tag(NextZineSection.Layout.rail)
                    Label("Compact grid", systemImage: "square.grid.2x2").tag(NextZineSection.Layout.grid)
                }
                if index > 0 {
                    Button("Move up", systemImage: "arrow.up") { edit { $0.swapAt(index, index - 1) } }
                }
                if index < sections.count - 1 {
                    Button("Move down", systemImage: "arrow.down") { edit { $0.swapAt(index, index + 1) } }
                }
                Button("Delete section", systemImage: "trash", role: .destructive) {
                    edit { $0.remove(at: index) }
                }
            }
        } label: {
            menuLabel(size: 34)
        }
        .accessibilityLabel("Section options")
    }

    private func cardMenu(_ itemID: String) -> some View {
        let location = locate(itemID)
        return Menu {
            Button(location.map { sections[$0.section].items[$0.item].note?.isEmpty == false } == true
                   ? "Edit note" : "Add a note", systemImage: "text.bubble") {
                promptText = location.flatMap { sections[$0.section].items[$0.item].note } ?? ""
                prompt = .note(itemID)
            }
            if let location {
                if location.item > 0 {
                    Button("Move earlier", systemImage: "arrow.left") {
                        edit { $0[location.section].items.swapAt(location.item, location.item - 1) }
                    }
                }
                if location.item < sections[location.section].items.count - 1 {
                    Button("Move later", systemImage: "arrow.right") {
                        edit { $0[location.section].items.swapAt(location.item, location.item + 1) }
                    }
                }
                if sections.count > 1 {
                    Menu("Move to section") {
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            if index != location.section {
                                Button(section.title) {
                                    edit { all in
                                        let entry = all[location.section].items.remove(at: location.item)
                                        all[index].items.append(entry)
                                    }
                                }
                            }
                        }
                    }
                }
                Button("Remove from zine", systemImage: "minus.circle", role: .destructive) {
                    edit { $0[location.section].items.remove(at: location.item) }
                }
            }
        } label: {
            menuLabel(size: 30)
                .padding(6)
        }
        .accessibilityLabel("Item options")
    }

    private func menuLabel(size: CGFloat) -> some View {
        Image(systemName: "ellipsis")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Ember.ink)
            .frame(width: size, height: size)
            .background(.regularMaterial, in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }

    private func locate(_ itemID: String) -> (section: Int, item: Int)? {
        for (s, section) in sections.enumerated() {
            if let i = section.items.firstIndex(where: { $0.itemId == itemID }) { return (s, i) }
        }
        return nil
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            NextBookmarkRoundButton(symbol: "plus", palette: NextLibraryStyle.palette) {
                picking = PickTarget(sectionID: sections.last?.id)
            }
            .accessibilityLabel("Add from Library")
            NextBookmarkRoundButton(symbol: "rectangle.stack.badge.plus", palette: NextLibraryStyle.palette) {
                promptText = ""
                prompt = .newSection
            }
            .accessibilityLabel("New section")
            Spacer(minLength: 8)
            Button {
                if published == nil { publish(thenShare: true) } else { showsShare = true }
            } label: {
                HStack(spacing: 8) {
                    if isWorking {
                        ProgressView().tint(Ember.canvas)
                    } else {
                        Image(systemName: published == nil ? "paperplane.fill" : "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(published == nil ? "Publish" : "Share")
                        .font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(Ember.canvas)
                .padding(.horizontal, 26)
                .frame(height: 50)
                .background(Ember.ink, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.nextBookmark)
            .disabled(isWorking || itemCount == 0)
            .opacity(itemCount == 0 ? 0.4 : 1)
            .accessibilityIdentifier("zine-publish")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background {
            Ember.canvas.opacity(0.94).ignoresSafeArea()
                .overlay(alignment: .top) { Rectangle().fill(Ember.line).frame(height: 1) }
        }
    }

    private var shareTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Share your zine" : "Share “\(title)”"
    }

    // MARK: Changes

    private func load() async {
        if phase != .loaded { phase = .loading }
        do {
            let zine = try await client.zine(id: id)
            title = zine.title
            intro = zine.intro ?? ""
            sections = zine.sections
            cards = zine.cards
            published = zine.published
            if let publishedAt = zine.published?.publishedAt {
                hasUnpublishedChanges = zine.updatedAt > publishedAt
            }
            phase = .loaded
        } catch {
            phase = .failed(NextAPIClient.describe(error))
        }
    }

    /// Changes the sections and saves them.
    private func edit(_ change: (inout [NextZineSection]) -> Void) {
        change(&sections)
        scheduleSave(after: .zero)
    }

    private func add(_ items: [NextItem], to sectionID: String?) {
        guard !items.isEmpty else { return }
        for item in items { cards[item.id] = item.asHomeCard }
        let entries = items.map { NextZineEntry(itemId: $0.id, note: nil) }
        edit { all in
            if let sectionID, let index = all.firstIndex(where: { $0.id == sectionID }) {
                all[index].items.append(contentsOf: entries)
            } else {
                all.append(NextZineSection(title: all.isEmpty ? "Start here" : "More", items: entries))
            }
        }
    }

    private func answer() {
        let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let asked = prompt
        prompt = nil
        switch asked {
        case .newSection:
            guard !text.isEmpty else { return }
            let section = NextZineSection(title: text)
            edit { $0.append(section) }
            picking = PickTarget(sectionID: section.id)
        case let .rename(sectionID):
            guard !text.isEmpty, let index = sections.firstIndex(where: { $0.id == sectionID }) else { return }
            edit { $0[index].title = text }
        case let .note(itemID):
            guard let location = locate(itemID) else { return }
            edit { $0[location.section].items[location.item].note = text.isEmpty ? nil : text }
        case nil:
            break
        }
    }

    /// Saves the whole draft after a pause; a newer change replaces a save not yet sent.
    private func scheduleSave(after delay: Duration) {
        guard phase == .loaded else { return }
        if published != nil { hasUnpublishedChanges = true }
        saveTask?.cancel()
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let intro = intro.trimmingCharacters(in: .whitespacesAndNewlines)
        let sections = sections
        saveTask = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            do {
                let saved = try await client.updateZine(
                    id: id, title: title.isEmpty ? "Untitled zine" : title, intro: intro, sections: sections)
                guard !Task.isCancelled else { return }
                cards.merge(saved.cards) { _, new in new }
                saveFailed = false
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { saveFailed = true }
            }
        }
    }

    /// Waits for the last change to be saved.
    private func flush() async {
        if let saveTask { await saveTask.value }
    }

    private func publish(thenShare: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            scheduleSave(after: .zero)
            await flush()
            do {
                let summary = try await client.publishZine(id: id, authorName: author)
                published = summary.published
                hasUnpublishedChanges = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                changed()
                if thenShare { showsShare = true }
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }

    private func sendPersonal() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let invite = try await client.zineInvite(id: id)
                guard let url = URL(string: invite.url) else { return }
                shareItem = NextZineShareItem(url: url, message: "I made you a zine: \(title)")
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }

    private func sharePublic() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let summary = try await client.zinePublicLink(id: id)
                published = summary.published
                guard let link = summary.published?.url, let url = URL(string: link) else { return }
                shareItem = NextZineShareItem(url: url, message: title)
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }

    private func unpublish() {
        Task {
            do {
                _ = try await client.unpublishZine(id: id)
                published = nil
                hasUnpublishedChanges = false
                changed()
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }

    private func deleteZine() {
        Task {
            do {
                saveTask?.cancel()
                try await client.deleteZine(id: id)
                changed()
                dismiss()
            } catch {
                failure = NextAPIClient.describe(error)
            }
        }
    }
}
