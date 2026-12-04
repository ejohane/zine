import QuartzCore
import UIKit

/// The frame side of `NextPerf`, active only under `-next-perf-log`: ends intervals on the frame
/// after their content was put on screen, and counts main-thread hitches (a gap between frames over
/// 1.5 times the frame interval). `window(_:)` logs the hitches since the last window:
///
///     NEXTPERF hitches <worst gap ms> window=<name> count=<n> frames=<n> hitchms=<total>
///
/// and each gap over 50 ms is logged as it happens (`NEXTPERF hitch <gap ms>`).
@MainActor
final class NextPerfFrames: NSObject {
    static let shared = NextPerfFrames()

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var waiting: [@Sendable () -> Void] = []
    private var frames = 0
    private var hitches = 0
    private var worst: Double = 0
    private var hitchTotal: Double = 0

    /// Starts the display link and routes `NextPerf.afterNextFrame` through it. Does nothing
    /// without `-next-perf-log`.
    static func start() {
        guard NextPerf.isLogging else { return }
        NextPerf.afterNextFrame = { work in
            DispatchQueue.main.async { NextPerfFrames.shared.waiting.append(work) }
        }
        shared.startLink()
    }

    /// Logs the hitches counted since the previous window and starts a new one.
    static func window(_ name: String) {
        guard NextPerf.isLogging else { return }
        let me = shared
        NextPerf.event("hitches", ms: me.worst,
                       detail: "window=\(name) count=\(me.hitches) frames=\(me.frames) hitchms=\(String(format: "%.0f", me.hitchTotal))")
        me.frames = 0
        me.hitches = 0
        me.worst = 0
        me.hitchTotal = 0
    }

    private func startLink() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let interval = link.duration > 0 ? link.duration : 1.0 / 60
        if last > 0 {
            let gap = link.timestamp - last
            frames += 1
            if gap > interval * 1.5 {
                hitches += 1
                let ms = gap * 1000
                worst = max(worst, ms)
                hitchTotal += ms - interval * 1000
                if ms > 50 { NextPerf.event("hitch", ms: ms) }
            }
        }
        last = link.timestamp
        if !waiting.isEmpty {
            let work = waiting
            waiting = []
            work.forEach { $0() }
        }
    }
}
