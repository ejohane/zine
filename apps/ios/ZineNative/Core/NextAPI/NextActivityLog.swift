import SwiftUI

/// The usage history as screens use it: set once by the signed-in app beside `recordNextOpen`
/// (`nextActivity`). Signed out, in previews and in screenshot fixtures it is `.none`, and nothing
/// is recorded.
struct NextActivityLog: Sendable {
    let recorder: NextActivityRecorder?

    static let none = NextActivityLog(recorder: nil)

    var isActive: Bool { recorder != nil }

    func record(_ event: NextActivityEvent) {
        guard let recorder else { return }
        Task { await recorder.record(event) }
    }

    /// `screen_viewed`: home, inbox, library, people, creator, bookmark, reader, search, settings,
    /// stats, status.
    func screen(_ name: String) {
        record(NextActivityEvent(.screenViewed, props: ["screen": .string(name)]))
    }

    /// `item_shown`, once per item per surface per local day (the recorder keeps the ledger).
    func shown(itemID: String, origin: NextOpenContext) {
        guard let recorder, origin.surface != nil else { return }
        Task { await recorder.recordShown(itemID: itemID, origin: origin) }
    }

    /// `onboarding_step`: a first-run step (`zine`, `follow`, `save`) was `viewed`, `completed` (the
    /// last step's button) or `skipped` (left from the header), with any counts worth knowing.
    func onboarding(step: String, action: String, extra: [String: NextActivityValue] = [:]) {
        var props = extra
        props["step"] = .string(step)
        props["action"] = .string(action)
        record(NextActivityEvent(.onboardingStep, surface: "welcome", props: props))
    }

    /// `item_progressed` at a milestone (25, 50 or 90 percent), with the seconds since the item
    /// was opened.
    func progressed(itemID: String, surface: String, percent: Int, seconds: TimeInterval) {
        record(NextActivityEvent(
            .itemProgressed, itemID: itemID, surface: surface,
            props: ["percent": .number(Double(percent)), "seconds": .number(max(0, seconds.rounded()))]))
    }
}

/// Records failed requests as `app_error`, the same failure at most once per ten minutes.
final class NextFailureReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var throttle = NextFailureThrottle()
    private let log: NextActivityLog

    init(log: NextActivityLog) { self.log = log }

    func report(_ failure: NextAPIFailure) {
        guard lock.withLock({ throttle.allows(failure) }) else { return }
        log.record(failure.event)
    }
}

private struct NextActivityLogKey: EnvironmentKey {
    static let defaultValue = NextActivityLog.none
}

extension EnvironmentValues {
    var nextActivity: NextActivityLog {
        get { self[NextActivityLogKey.self] }
        set { self[NextActivityLogKey.self] = newValue }
    }
}

enum NextActivityVisibility {
    /// Whether at least half of `frame` (in the window's coordinates) is on the screen.
    static func isMostlyOnScreen(_ frame: CGRect, screen: CGRect = screenBounds) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        let shown = frame.intersection(screen)
        guard !shown.isNull else { return false }
        return shown.width * shown.height >= 0.5 * frame.width * frame.height
    }

    /// The screen's bounds, set by the app at launch (`UIScreen.main.bounds`).
    nonisolated(unsafe) static var screenBounds = CGRect(x: 0, y: 0, width: 100_000, height: 100_000)
}

/// Records `screen_viewed` each time the screen appears.
private struct NextScreenModifier: ViewModifier {
    let name: String
    @Environment(\.nextActivity) private var activity

    func body(content: Content) -> some View {
        content.onAppear { activity.screen(name) }
    }
}

/// Records `item_shown` once the view has been at least half on screen for a second.
private struct NextItemShownModifier: ViewModifier {
    let itemID: String
    let origin: NextOpenContext
    @Environment(\.nextActivity) private var activity
    @State private var onScreen = false
    @State private var appeared = false

    func body(content: Content) -> some View {
        if activity.isActive, origin.surface != nil {
            content
                .onGeometryChange(for: Bool.self) { proxy in
                    NextActivityVisibility.isMostlyOnScreen(proxy.frame(in: .global))
                } action: { onScreen = $0 }
                .onAppear { appeared = true }
                .onDisappear { appeared = false }
                .task(id: onScreen && appeared) {
                    guard onScreen && appeared else { return }
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    activity.shown(itemID: itemID, origin: origin)
                }
        } else {
            content
        }
    }
}

extension View {
    /// `screen_viewed` with this screen's name each time it appears.
    func nextScreen(_ name: String) -> some View {
        modifier(NextScreenModifier(name: name))
    }

    /// `item_shown` for the card or row once it has been on screen for a second, and the origin an
    /// open from it carries (`nextOpenOrigin`).
    func nextItemShown(_ itemID: String, origin: NextOpenContext) -> some View {
        modifier(NextItemShownModifier(itemID: itemID, origin: origin))
            .environment(\.nextOpenOrigin, origin)
    }
}
