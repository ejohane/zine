import SwiftUI

private typealias Ember = ZineNextTokens.Colors

extension NextCardItem {
    /// Not saved yet: a starter item or an Inbox arrival a new reader's edition holds
    /// (docs/starter-edition.md). Its card carries a save button; opening it saves it too.
    var isWaiting: Bool { seed?.card.status == "received" }
}

/// The small + on a waiting card: saves it (`PATCH /v1/items/{id}` with `{"status":"saved"}`) and
/// shows a check. The card keeps its place until Home next reloads.
struct NextWaitingSaveButton: View {
    let itemID: String
    var diameter: CGFloat = 28

    @Environment(\.nextAPIClient) private var client
    @State private var state: SaveState = .idle

    private enum SaveState { case idle, saving, saved }

    var body: some View {
        Button {
            guard state == .idle, let client else { return }
            ActionRowHaptics.play()
            state = .saving
            Task {
                do {
                    try await client.setStatusSaved(itemID: itemID)
                    state = .saved
                } catch {
                    state = .idle
                }
            }
        } label: {
            ZStack {
                Circle().fill(state == .saved ? Ember.accent : Color.black.opacity(0.55))
                if state == .saving {
                    ProgressView().controlSize(.mini).tint(.white)
                } else {
                    Image(systemName: state == .saved ? "checkmark" : "plus")
                        .font(.system(size: diameter * 0.5, weight: .semibold))
                        .foregroundStyle(state == .saved ? Ember.onAccent : .white)
                }
            }
            .frame(width: diameter, height: diameter)
            .frame(width: max(diameter, 44), height: max(diameter, 44))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(state != .idle)
        .accessibilityLabel(state == .saved ? "Saved" : "Save")
        .accessibilityIdentifier("home-card-save")
    }
}
