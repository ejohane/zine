import Foundation
import Nuke
import UIKit

/// The app's one image pipeline.
///
/// - Decoding: pictures shown by `CachedRemoteImage` are shrunk while they are decoded (ImageIO
///   thumbnailing, `request(for:points:fit:scale:)`), to a canonical size a little over what is
///   shown (`AppImageSizing`), never decoded whole and resized after.
/// - Disk (`dataCachePolicy = .storeAll`, 300 MB, least recently used out first): a picture's
///   original bytes once, keyed by URL, plus each decoded size re-encoded small (a phone card's
///   picture is ~50–120 KB against a 100 KB–5 MB original). The original lets a new size be made
///   without the network; the small copies make a relaunch a small JPEG decode with no
///   thumbnailing of the original. The API's picture URLs carry `?v=<hash of the source>`, so a
///   key changes only when the picture does.
/// - Memory: a cache of its own, sized for a phone (`AppImageSizing.memoryCostLimit`), emptied
///   on a memory warning (with the prefetches and the stand-in index) and trimmed to a tenth in
///   the background.
enum AppImagePipeline {
    static let shared: ImagePipeline = {
        MemoryWarnings.install()
        return ImagePipeline(configuration: configuration)
    }()

    /// Decoded pictures in memory.
    static let memoryCache = ImageCache(
        costLimit: AppImageSizing.memoryCostLimit(physicalMemory: ProcessInfo.processInfo.physicalMemory))

    private static var configuration: ImagePipeline.Configuration {
        var configuration = ImagePipeline.Configuration.withDataCache(
            name: "app.zine.native.images",
            sizeLimit: 300 * 1024 * 1024
        )
        configuration.imageCache = memoryCache
        configuration.dataCachePolicy = .storeAll
        configuration.makeImageEncoder = { _ in ImageEncoders.Default(compressionQuality: 0.85) }
#if DEBUG
        // The fixtures serve their pictures from the same in-process stub as their API.
        if NextHomeFixtureServer.servesImages || NextLibraryFixtureServer.isActive {
            let session = URLSessionConfiguration.default
            session.urlCache = nil
            session.protocolClasses = [NextHomeFixtureServer.self, NextLibraryFixtureServer.self]
                + (session.protocolClasses ?? [])
            configuration.dataLoader = DataLoader(configuration: session)
        }
#endif
        if NextPerf.isLogging {
            // Timing only: the same decoder, measured (`NEXTPERF image.decode`).
            configuration.makeImageDecoder = { context in
                ImageDecoderRegistry.shared.decoder(for: context).map {
                    NextPerfTimedDecoder(base: $0, thumbnail: context.request.thumbnail != nil)
                }
            }
        }
        return configuration
    }

    /// The request for `url` drawn in a box of `points` at `scale`: decoded straight to the box's
    /// canonical pixel size. Nil for an empty box. Every view and prefetch of a picture at a size
    /// goes through here, so they share one cache entry.
    static func request(
        for url: URL, points: CGSize, fit: AppImageSizing.Fit = .fill, scale: CGFloat,
        priority: ImageRequest.Priority = .high
    ) -> ImageRequest? {
        guard let box = AppImageSizing.pixelBox(points: points, scale: scale) else { return nil }
        var request = ImageRequest(url: url, priority: priority)
        request.thumbnail = ImageRequest.ThumbnailOptions(
            size: box, unit: .pixels, contentMode: fit == .fill ? .aspectFill : .aspectFit)
        return request
    }

    /// A small copy of `url` (at most `maxPixels` on its longer side), for reading a picture's
    /// colours: decoded at that size, cached like any other size.
    static func smallImage(for url: URL, maxPixels: CGFloat = 64) async -> UIImage? {
        var request = ImageRequest(url: url, priority: .high)
        request.thumbnail = ImageRequest.ThumbnailOptions(maxPixelSize: Float(AppImageSizing.bucket(maxPixels)))
        return try? await shared.image(for: request)
    }

    // MARK: Stand-ins

    @MainActor private static var variants = AppImageVariantIndex<URL, ImageRequest.ThumbnailOptions>()

    /// Notes that `request` has been asked for, so another size of the same picture can stand in
    /// for it later.
    @MainActor static func record(_ request: ImageRequest) {
        guard let url = request.url, let thumbnail = request.thumbnail else { return }
        variants.record(thumbnail, of: url)
    }

    /// What can be drawn for `request` this instant: the picture itself if it is in memory,
    /// otherwise the largest other size of it that is, otherwise nil. Synchronous, so a view
    /// shows it in its first frame.
    @MainActor static func memoryImage(for request: ImageRequest) -> (image: UIImage, exact: Bool)? {
        let cache = shared.cache
        if let container = cache[request], !container.isPreview {
            return (container.image, true)
        }
        guard let url = request.url else { return nil }
        var best: UIImage?
        var bestPixels: CGFloat = 0
        for thumbnail in variants.variants(of: url) where thumbnail != request.thumbnail {
            var other = request
            other.thumbnail = thumbnail
            guard let image = cache[other]?.image else { continue }
            let pixels = image.size.width * image.scale * image.size.height * image.scale
            if pixels > bestPixels {
                best = image
                bestPixels = pixels
            }
        }
        return best.map { ($0, false) }
    }

    // MARK: Prefetching

    private static let prefetcher = ImagePrefetcher(
        pipeline: shared,
        destination: .diskCache,
        maxConcurrentRequestCount: 4
    )

    /// Older screens: fetches originals to disk ahead of time.
    static func prefetch(_ urls: [URL]) {
        prefetcher.startPrefetching(with: urls)
    }

    // MARK: Memory

    @MainActor static func releaseMemory() {
        memoryCache.removeAll()
        variants.removeAll()
        AppImagePrefetchQueue.shared.cancelAll()
    }

    private enum MemoryWarnings {
        nonisolated(unsafe) private static var observer: NSObjectProtocol?

        static func install() {
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { AppImagePipeline.releaseMemory() }
            }
        }
    }
}

/// Wraps the pipeline's decoder under `-next-perf-log` to log how long each decode takes, on which
/// thread, how many bytes it read and how many pixels it made (`thumb=1`: shrunk while decoding).
private struct NextPerfTimedDecoder: ImageDecoding {
    let base: any ImageDecoding
    let thumbnail: Bool

    var isAsynchronous: Bool { base.isAsynchronous }

    func decode(_ data: Data) throws -> ImageContainer {
        let start = NextPerf.now()
        let container = try base.decode(data)
        let image = container.image
        let pixels = "\(Int(image.size.width * image.scale))x\(Int(image.size.height * image.scale))"
        NextPerf.event(
            "image.decode", ms: NextPerf.now() - start,
            detail: "bytes=\(data.count) px=\(pixels) thumb=\(thumbnail ? 1 : 0)")
        return container
    }

    func decodePartiallyDownloadedData(_ data: Data) -> ImageContainer? {
        base.decodePartiallyDownloadedData(data)
    }
}
