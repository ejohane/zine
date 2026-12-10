import SwiftUI

private typealias Ember = ZineNextTokens.Colors

/// Picking saves for a zine: the newest saves, or a search over all of them, ticked one by one.
/// Items already in the zine are left out.
struct NextZinePickerView: View {
    let client: NextAPIClient
    let excluded: Set<String>
    let add: ([NextItem]) -> Void

    @State private var recent: [NextItem] = []
    @State private var results: [NextItem]?
    @State private var query = ""
    @State private var chosen: [NextItem] = []
    @State private var isLoading = true
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var shown: [NextItem] {
        (results ?? recent).filter { !excluded.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if isLoading && shown.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else if let failure {
                    Text(failure).foregroundStyle(Ember.muted).listRowBackground(Color.clear)
                } else if shown.isEmpty {
                    Text(results == nil ? "Nothing saved yet." : "No saves match.")
                        .foregroundStyle(Ember.muted)
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { item in
                    row(item)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Ember.canvas.ignoresSafeArea())
            .navigationTitle(results == nil ? "Recent saves" : "Results")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your library")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                        add(chosen)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(chosen.isEmpty)
                }
            }
            .task { await loadRecent() }
            .task(id: query) { await search() }
        }
    }

    private func row(_ item: NextItem) -> some View {
        let picked = chosen.contains { $0.id == item.id }
        let row = NextLibraryRow(item: item)
        return Button {
            if picked { chosen.removeAll { $0.id == item.id } } else { chosen.append(item) }
        } label: {
            HStack(spacing: 14) {
                NextLibraryThumbnail(row: row, slot: CGSize(width: 96, height: 54))
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.system(size: 16))
                        .foregroundStyle(Ember.ink)
                        .lineLimit(2)
                    if let creator = row.creator {
                        Text(creator)
                            .font(.system(size: 14))
                            .foregroundStyle(Ember.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(picked ? Ember.accent : Ember.outline)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func loadRecent() async {
        isLoading = true
        defer { isLoading = false }
        do {
            recent = try await client.items(NextItemQuery(limit: NextAPIClient.maxPageSize)).items
            failure = nil
        } catch {
            failure = NextAPIClient.describe(error)
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        if let found = try? await client.search(text, limit: 50) {
            guard !Task.isCancelled else { return }
            results = found.items
        }
    }
}
