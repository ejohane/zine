import Foundation
import Nuke

/// Decodes pictures into memory just before they scroll into view, at the sizes their views will
/// ask for, so a card arrives with its picture rather than a placeholder.
///
/// A screen registers each of its lists ("pages") as positions, top to bottom, each with the
/// requests its views will make (`AppImagePipeline.request`). As a position appears the queue
/// loads the next `ahead` positions in the direction of travel and cancels what it started that
/// the list has moved away from (`AppImagePrefetchWindow`). Registering also loads a page's first
/// `firstScreen` positions, so a page next door is ready before it is swiped to.
///
/// Prefetches run at low priority, at most `maxConcurrent` at a time; a view's own request (high
/// priority) for the same picture joins the running prefetch and raises it, and is never queued
/// behind one.
@MainActor
final class AppImagePrefetchQueue {
    static let shared = AppImagePrefetchQueue(pipeline: AppImagePipeline.shared)

    static let ahead = 12
    static let behind = 4
    static let maxConcurrent = 3

    /// What makes two requests the same picture at the same size.
    private struct RequestID: Hashable {
        var url: URL?
        var thumbnail: ImageRequest.ThumbnailOptions?

        init(_ request: ImageRequest) {
            url = request.url
            thumbnail = request.thumbnail
        }
    }

    private struct Page {
        var keys: [AnyHashable: Int]
        var requests: [[ImageRequest]]
        var signature: [AnyHashable]
        var window = AppImagePrefetchWindow(ahead: AppImagePrefetchQueue.ahead, behind: AppImagePrefetchQueue.behind)
        /// Positions with prefetches started and not cancelled.
        var started: Set<Int> = []
    }

    private let prefetcher: ImagePrefetcher
    private var pages: [String: Page] = [:]

    init(pipeline: ImagePipeline) {
        prefetcher = ImagePrefetcher(
            pipeline: pipeline, destination: .memoryCache, maxConcurrentRequestCount: Self.maxConcurrent)
        prefetcher.priority = .low
    }

    /// Sets a page's positions: `positions[i]` is the key the views at position `i` report
    /// (`shown`) and the requests they will make. Starts the first `firstScreen` positions. A page
    /// registered again with the same positions keeps its state.
    func register(page: String, positions: [(key: AnyHashable, requests: [ImageRequest])], firstScreen: Int) {
        let requests = positions.map(\.requests)
        let signature: [AnyHashable] = positions.flatMap { position in
            [position.key] + position.requests.map { AnyHashable(RequestID($0)) }
        }
        if let existing = pages[page], existing.signature == signature { return }
        if let existing = pages[page] { stop(existing.started, of: existing) }
        var keys: [AnyHashable: Int] = [:]
        for (index, position) in positions.enumerated() where keys[position.key] == nil {
            keys[position.key] = index
        }
        var registered = Page(keys: keys, requests: requests, signature: signature)
        start(Array(0..<min(firstScreen, requests.count)), of: &registered)
        pages[page] = registered
    }

    /// A view at `key` on `page` has appeared: load what comes next, drop what is far behind.
    func shown(page: String, key: AnyHashable) {
        guard var current = pages[page], let index = current.keys[key] else { return }
        let (wanted, keep) = current.window.shown(index, count: current.requests.count)
        let far = current.started.filter { !keep.contains($0) }
        stop(far, of: current)
        current.started.subtract(far)
        // The shown position's own views load it themselves now.
        current.started.remove(index)
        start(wanted, of: &current)
        pages[page] = current
    }

    /// Stops every prefetch (a memory warning).
    func cancelAll() {
        prefetcher.stopPrefetching()
        for key in pages.keys { pages[key]?.started.removeAll() }
    }

    private func start(_ positions: [Int], of page: inout Page) {
        let fresh = positions.filter { page.requests.indices.contains($0) && !page.started.contains($0) }
        guard !fresh.isEmpty else { return }
        page.started.formUnion(fresh)
        let requests = fresh.flatMap { page.requests[$0] }
        requests.forEach(AppImagePipeline.record)
        prefetcher.startPrefetching(with: requests)
    }

    private func stop(_ positions: some Sequence<Int>, of page: Page) {
        let requests = positions.flatMap { page.requests.indices.contains($0) ? page.requests[$0] : [] }
        guard !requests.isEmpty else { return }
        prefetcher.stopPrefetching(with: requests)
    }
}
