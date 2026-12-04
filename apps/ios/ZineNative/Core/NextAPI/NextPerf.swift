import Foundation
import os

/// Timing for new Home and the new bookmark page. Always emits signposts (subsystem
/// `app.zine.native`, category `perf`), which cost next to nothing unless Instruments records them.
/// Launched with `-next-perf-log`, it also prints one line per interval or event,
///
///     NEXTPERF <name> <ms> <detail>
///
/// to stdout and the unified log, so a run can be measured from
/// `simctl launch --console-pty` or `log stream` without Instruments. See `apps/ios/README.md`
/// ("Performance measurements") for the names and the scripts that read them.
///
/// Intervals are keyed by name. `begin` starts one (replacing an unfinished one of the same name);
/// `end` finishes it. An interval begun with `parts` or `waitsForImages` ends by itself once every
/// part has been `complete`d and no image load is in flight, on the next frame. Nothing here
/// changes what the app does: with the flag off, only signposts are emitted.
enum NextPerf {
    static let isLogging = ProcessInfo.processInfo.arguments.contains("-next-perf-log")

    static let signposter = OSSignposter(subsystem: "app.zine.native", category: "perf")
    private static let logger = Logger(subsystem: "app.zine.native", category: "perf")

    /// Runs `work` after the next frame is drawn. Set by the app (`NextPerfFrames`); without it,
    /// on the next turn of the main queue.
    nonisolated(unsafe) static var afterNextFrame: (@escaping @Sendable () -> Void) -> Void = { work in
        DispatchQueue.main.async(execute: work)
    }

    /// Milliseconds on the monotonic clock.
    static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }

    /// When the process started, on the same clock as `now()`: the start of every `launch.*` interval.
    static let processStart: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return now() }
        let start = info.kp_proc.p_un.__p_starttime
        let startWall = Double(start.tv_sec) * 1000 + Double(start.tv_usec) / 1000
        let ageMs = Date().timeIntervalSince1970 * 1000 - startWall
        return now() - max(0, ageMs)
    }()

    private struct Pending {
        var start: Double
        var detail: String
        var parts: Set<String>
        var waitsForImages: Bool
        var state: OSSignpostIntervalState
    }

    private struct State {
        var pending: [String: Pending] = [:]
        /// When each name last began, kept after it ends, for `elapsed(since:)`.
        var started: [String: Double] = [:]
        var onceDone: Set<String> = []
        var imagesInFlight = 0
        var screen = "launch"
        var screenRequests = 0
        var screenDuplicates = 0
        var inFlightRequests: [String: Int] = [:]
        var recentRequests: [String: Double] = [:]
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    // MARK: Intervals

    /// Begins `name` from process start, the first time only: the `launch.*` intervals.
    static func beginFromLaunchOnce(_ name: String, parts: Set<String> = [], waitsForImages: Bool = false) {
        let first = state.withLock { $0.onceDone.insert("begin:" + name).inserted }
        guard first else { return }
        begin(name, parts: parts, waitsForImages: waitsForImages, start: processStart)
    }

    static func begin(
        _ name: String, detail: String = "", parts: Set<String> = [], waitsForImages: Bool = false,
        start: Double? = nil
    ) {
        let start = start ?? now()
        let signpost = signposter.beginInterval("interval", id: signposter.makeSignpostID(), "\(name, privacy: .public)")
        let old = state.withLock { state -> Pending? in
            let old = state.pending[name]
            state.pending[name] = Pending(start: start, detail: detail, parts: parts,
                                          waitsForImages: waitsForImages, state: signpost)
            state.started[name] = start
            return old
        }
        if let old { signposter.endInterval("interval", old.state, "\(name, privacy: .public) replaced") }
    }

    static func isPending(_ name: String) -> Bool {
        state.withLock { $0.pending[name] != nil }
    }

    /// Ends `name` now, if it is pending, and logs its duration.
    static func end(_ name: String, detail: String = "") {
        let finished = state.withLock { $0.pending.removeValue(forKey: name) }
        guard let finished else { return }
        let ms = now() - finished.start
        signposter.endInterval("interval", finished.state, "\(name, privacy: .public)")
        emit(name, ms, [finished.detail, detail].filter { !$0.isEmpty }.joined(separator: " "))
    }

    /// Ends `name` after the next frame is drawn.
    static func endAfterFrame(_ name: String, detail: String = "") {
        guard isPending(name) else { return }
        afterNextFrame { end(name, detail: detail) }
    }

    /// Marks one part of `name` done; the interval ends (after a frame) once all are and, if it
    /// waits for images, none is loading.
    static func complete(_ name: String, part: String) {
        // Whether the interval is ready to end and waits for images; nil while it is not ready.
        let waitsForImages = state.withLock { state -> Bool? in
            guard var pending = state.pending[name] else { return nil }
            pending.parts.remove(part)
            state.pending[name] = pending
            guard pending.parts.isEmpty, !pending.waitsForImages || state.imagesInFlight == 0 else { return nil }
            return pending.waitsForImages
        }
        guard let waitsForImages else { return }
        if waitsForImages { endWhenImagesSettle(name) } else { endAfterFrame(name) }
    }

    /// Ends `name` two frames from now unless it waits for images and one has started loading
    /// meanwhile (pictures start loading as their views appear); `imageFinished` ends it then.
    private static func endWhenImagesSettle(_ name: String) {
        afterNextFrame {
            afterNextFrame {
                let idle = state.withLock { state in
                    state.pending[name].map { !$0.waitsForImages || state.imagesInFlight == 0 } ?? false
                }
                if idle { end(name) }
            }
        }
    }

    /// Milliseconds since `name` last began (whether or not it has ended), or nil.
    static func elapsed(since name: String) -> Double? {
        state.withLock { $0.started[name] }.map { now() - $0 }
    }

    /// Logs the time since process start under `name`, the first time only.
    static func sinceLaunchOnce(_ name: String, detail: String = "") {
        let first = state.withLock { $0.onceDone.insert(name).inserted }
        guard first else { return }
        signposter.emitEvent("event", "\(name, privacy: .public)")
        emit(name, now() - processStart, detail)
    }

    /// A measured value, logged as is.
    static func event(_ name: String, ms: Double, detail: String = "") {
        signposter.emitEvent("event", "\(name, privacy: .public)")
        emit(name, ms, detail)
    }

    // MARK: Named journeys

    /// A card was tapped (or a fixture opened one): the bookmark page's intervals start.
    /// `bookmark.open.shell` ends when the page is on screen in any state, `bookmark.open.first`
    /// when the item's content is, `bookmark.open.full` once the item has been read again, the
    /// creator's other items have arrived, the page colour is applied (or there is none) and no
    /// picture is still loading.
    static func bookmarkOpened(_ id: String, preloaded: Bool) {
        let detail = "item=\(id) preloaded=\(preloaded ? 1 : 0)"
        begin("bookmark.open.shell", detail: detail)
        begin("bookmark.open.first", detail: detail)
        begin("bookmark.open.full", detail: detail, parts: ["load", "tint"], waitsForImages: true)
    }

    /// Back from a page over new Home: `back.home` ends when Home appears, `back.transition` when
    /// the page has gone.
    static func backTapped() {
        begin("back.home")
        begin("back.transition")
    }

    // MARK: Images

    static func imageStarted() {
        state.withLock { $0.imagesInFlight += 1 }
    }

    static func imageFinished() {
        let ready = state.withLock { state -> [String] in
            state.imagesInFlight = max(0, state.imagesInFlight - 1)
            guard state.imagesInFlight == 0 else { return [] }
            return state.pending.filter { $0.value.waitsForImages && $0.value.parts.isEmpty }.map(\.key)
        }
        ready.forEach { endWhenImagesSettle($0) }
    }

    // MARK: Requests and screens

    /// A screen visit starts: logs how many `/v1` requests the previous one made.
    static func enterScreen(_ name: String) {
        guard isLogging else { return }
        let previous = state.withLock { state -> (String, Int, Int) in
            defer {
                state.screen = name
                state.screenRequests = 0
                state.screenDuplicates = 0
            }
            return (state.screen, state.screenRequests, state.screenDuplicates)
        }
        emit("visit.requests", Double(previous.1), "screen=\(previous.0) duplicates=\(previous.2) next=\(name)")
    }

    /// A request is about to be sent. Returns whether an identical one is in flight ("inflight"),
    /// finished in the last two seconds ("recent"), or neither ("no").
    static func requestStarted(_ key: String) -> String {
        let at = now()
        return state.withLock { state in
            state.recentRequests = state.recentRequests.filter { at - $0.value < 2000 }
            let duplicate = (state.inFlightRequests[key] ?? 0) > 0 ? "inflight"
                : state.recentRequests[key] != nil ? "recent" : "no"
            state.inFlightRequests[key, default: 0] += 1
            state.screenRequests += 1
            if duplicate != "no" { state.screenDuplicates += 1 }
            return duplicate
        }
    }

    static func requestFinished(_ key: String, ms: Double, detail: String) {
        let screen = state.withLock { state -> String in
            state.inFlightRequests[key] = max(0, (state.inFlightRequests[key] ?? 1) - 1)
            state.recentRequests[key] = now()
            return state.screen
        }
        emit("api", ms, "\(detail) screen=\(screen)")
    }

    // MARK: Output

    private static func emit(_ name: String, _ ms: Double, _ detail: String) {
        guard isLogging else { return }
        let thread = Thread.isMainThread ? "main" : "bg"
        let line = "NEXTPERF \(name) \(String(format: "%.1f", ms)) \(detail) t=\(String(format: "%.0f", now() - processStart)) thread=\(thread)"
        print(line)
        logger.notice("\(line, privacy: .public)")
    }
}
