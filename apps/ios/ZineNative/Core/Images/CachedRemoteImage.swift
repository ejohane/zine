import Nuke
import NukeUI
import SwiftUI
import UIKit

struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL?
    let targetSize: CGSize
    let contentMode: SwiftUI.ContentMode
    let onImageLoaded: (@MainActor @Sendable (UIImage) -> Void)?
    @ViewBuilder let placeholder: () -> Placeholder
    /// Timing under `-next-perf-log` (`NEXTPERF image`); does nothing otherwise.
    @State private var perf = NextPerfImageLoad()

    init(
        url: URL?,
        targetSize: CGSize,
        contentMode: SwiftUI.ContentMode = .fill,
        onImageLoaded: (@MainActor @Sendable (UIImage) -> Void)? = nil,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.targetSize = targetSize
        self.contentMode = contentMode
        self.onImageLoaded = onImageLoaded
        self.placeholder = placeholder
    }

    var body: some View {
        LazyImage(request: request) { state in
            if let image = state.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .pipeline(AppImagePipeline.shared)
        .onStart { [perf] _ in perf.started() }
        .onCompletion { [perf, targetSize] result in
            perf.finished(result, targetSize: targetSize)
            guard case let .success(response) = result else { return }
            onImageLoaded?(response.image)
        }
        .onDisappear(perform: { [perf] in perf.disappeared() })
    }

    private var request: ImageRequest? {
        guard let url else { return nil }
        let resize = ImageProcessors.Resize(
            size: targetSize,
            unit: .points,
            contentMode: contentMode == .fill ? .aspectFill : .aspectFit,
            crop: contentMode == .fill
        )
        return ImageRequest(
            url: url,
            processors: [NextPerf.isLogging ? NextPerfTimedProcessor(base: resize) : resize]
        )
    }
}

/// One image view's load, for `-next-perf-log`: whether it came from memory, disk or the network,
/// how long it took from start to finish, and the pixels made against the pixels shown. A load
/// cancelled because the view went away counts as finished, so intervals waiting on images end.
@MainActor
final class NextPerfImageLoad {
    private var start: Double?

    func started() {
        guard NextPerf.isLogging else { return }
        if start == nil { NextPerf.imageStarted() }
        start = NextPerf.now()
    }

    func finished(_ result: Result<ImageResponse, Error>, targetSize: CGSize) {
        guard NextPerf.isLogging else { return }
        let began = start
        start = nil
        let ms = began.map { NextPerf.now() - $0 } ?? 0
        switch result {
        case let .success(response):
            let cache = switch response.cacheType {
            case .memory?: "memory"
            case .disk?: "disk"
            case nil: "network"
            }
            let image = response.image
            let scale = UIScreen.main.scale
            NextPerf.event("image", ms: ms, detail: [
                "cache=\(cache)",
                "target=\(Int(targetSize.width * scale))x\(Int(targetSize.height * scale))",
                "out=\(Int(image.size.width * image.scale))x\(Int(image.size.height * image.scale))",
                "url=\(response.request.url?.path ?? "?")",
            ].joined(separator: " "))
        case let .failure(error):
            NextPerf.event("image.failed", ms: ms, detail: "\(error)")
        }
        if began != nil { NextPerf.imageFinished() }
    }

    func disappeared() {
        guard NextPerf.isLogging, let began = start else { return }
        start = nil
        NextPerf.event("image.cancelled", ms: NextPerf.now() - began)
        NextPerf.imageFinished()
    }
}

/// The resize, timed under `-next-perf-log` (`NEXTPERF image.process`): with Nuke's default
/// decoder this is where a picture's pixels are actually decoded and scaled down. Same identifiers
/// as the resize it wraps, so cache keys do not change.
struct NextPerfTimedProcessor: ImageProcessing {
    let base: ImageProcessors.Resize

    var identifier: String { base.identifier }
    var hashableIdentifier: AnyHashable { base.hashableIdentifier }

    func process(_ image: PlatformImage) -> PlatformImage? {
        let start = NextPerf.now()
        let output = base.process(image)
        let input = "\(image.cgImage?.width ?? 0)x\(image.cgImage?.height ?? 0)"
        let made = output.map { "\($0.cgImage?.width ?? 0)x\($0.cgImage?.height ?? 0)" } ?? "nil"
        NextPerf.event("image.process", ms: NextPerf.now() - start, detail: "in=\(input) out=\(made)")
        return output
    }
}
