import Foundation
import Nuke
import UIKit

enum AppImagePipeline {
    static let shared = ImagePipeline(configuration: configuration)

    private static var configuration: ImagePipeline.Configuration {
        var configuration = ImagePipeline.Configuration.withDataCache(
            name: "app.zine.native.images",
            sizeLimit: 300 * 1024 * 1024
        )
#if DEBUG
        // The fixtures serve their pictures from the same in-process stub as their API.
        if NextHomeFixtureServer.servesImages {
            let session = URLSessionConfiguration.default
            session.urlCache = nil
            session.protocolClasses = [NextHomeFixtureServer.self] + (session.protocolClasses ?? [])
            configuration.dataLoader = DataLoader(configuration: session)
        }
#endif
        if NextPerf.isLogging {
            // Timing only: the same decoder, measured (`NEXTPERF image.decode`).
            configuration.makeImageDecoder = { context in
                ImageDecoderRegistry.shared.decoder(for: context).map(NextPerfTimedDecoder.init)
            }
        }
        return configuration
    }

    private static let prefetcher = ImagePrefetcher(
        pipeline: shared,
        destination: .diskCache,
        maxConcurrentRequestCount: 4
    )

    static func prefetch(_ urls: [URL]) {
        prefetcher.startPrefetching(with: urls)
    }
}

/// Wraps the pipeline's decoder under `-next-perf-log` to log how long each full decode takes, on
/// which thread, how many bytes it read and how many pixels it made.
private struct NextPerfTimedDecoder: ImageDecoding {
    let base: any ImageDecoding

    var isAsynchronous: Bool { base.isAsynchronous }

    func decode(_ data: Data) throws -> ImageContainer {
        let start = NextPerf.now()
        let container = try base.decode(data)
        let image = container.image
        let pixels = "\(Int(image.size.width * image.scale))x\(Int(image.size.height * image.scale))"
        NextPerf.event("image.decode", ms: NextPerf.now() - start, detail: "bytes=\(data.count) px=\(pixels)")
        return container
    }

    func decodePartiallyDownloadedData(_ data: Data) -> ImageContainer? {
        base.decodePartiallyDownloadedData(data)
    }
}
