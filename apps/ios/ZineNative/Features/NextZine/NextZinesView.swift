import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// Settings, then Zines: the ones you made, then the ones friends sent, with + to start one. They
/// were a shelf in Library until Erik asked for them here "for now" (31 Dec 2026).
struct NextZinesView: View {
    let client: NextAPIClient
    let cache: NextItemCache?

    @State private var zines: [NextZineSummary] = []
    @State private var received: [NextReceivedZine] = []
    @State private var loaded = false
    @State private var failure: String?
    @State private var isNaming = false
    @State private var name = ""
    @State private var createFailed = false
    @State private var opened: Route?

    /// A zine just made, opened in the editor.
    private struct Route: Hashable {
        let id: String
        let title: String
    }

    var body: some View {
        GeometryReader { proxy in
            let grid = NextLibraryGrid(width: proxy.size.width)
            ScrollView {
                Group {
                    if loaded, let failure, zines.isEmpty, received.isEmpty {
                        NextLibraryMessage(text: "Your zines didn't load. \(failure)") { Task { await load() } }
                    } else if loaded {
                        NextZineShelf(
                            zines: zines, received: received,
                            columns: Array(
                                repeating: GridItem(.fixed(grid.tileWidth), spacing: grid.tileGap, alignment: .top),
                                count: grid.tileColumns),
                            side: grid.tileWidth, client: client, cache: cache, newZine: ask,
                            changed: { Task { await load() } })
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                }
                .padding(.horizontal, grid.margin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .background(Ember.canvas.ignoresSafeArea())
        .navigationTitle("Zines")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New zine", systemImage: "plus", action: ask)
                    .accessibilityIdentifier("zines-new")
            }
        }
        .tint(Ember.ink)
        .alert("New zine", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: create)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Pick saves to lay out like Home, then text it to someone.")
        }
        .alert("Couldn't create the zine", isPresented: $createFailed) {
            Button("OK", role: .cancel) {}
        }
        .navigationDestination(item: $opened) { route in
            NextZineEditorView(id: route.id, title: route.title, client: client, cache: cache) {
                Task { await load() }
            }
            .zineTabStackPage()
        }
        .task { await load() }
        .nextScreen("zines")
        .accessibilityIdentifier("zines-page")
    }

    private func ask() {
        name = ""
        isNaming = true
    }

    private func load() async {
        async let sent = try? client.receivedZines()
        do {
            zines = try await client.zines().zines
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            failure = NextAPIClient.describe(error)
        }
        if let sent = await sent { received = sent }
        loaded = true
    }

    /// Creates the draft and opens it in the editor.
    private func create() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            do {
                let zine = try await client.createZine(title: name)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await load()
                opened = Route(id: zine.id, title: zine.title)
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                createFailed = true
            }
        }
    }
}
