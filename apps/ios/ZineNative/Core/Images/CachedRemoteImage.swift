import Nuke
import NukeUI
import SwiftUI
import UIKit

/// A remote picture, decoded at the size it is drawn (`AppImagePipeline.request`). In its first
/// frame it draws the picture from memory if it is there, or another size of the same picture
/// that is (the card's picture under the bookmark page's larger one), or the placeholder; a
/// larger size replaces a stand-in in place, with no fade. `.fill` crops to the view's frame.
struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL?
    let targetSize: CGSize
    let contentMode: SwiftUI.ContentMode
    let onImageLoaded: (@MainActor @Sendable (UIImage) -> Void)?
    /// The address holds no picture the app can draw (`AppImagePipeline.isDead`).
    let onDead: (@MainActor @Sendable () -> Void)?
    /// Under `-next-perf-log`, logs `<name>.first` (what the view drew when it appeared: the
    /// picture, a stand-in or the placeholder) and `<name>.full` (the picture drawn), each timed
    /// from the last card tap.
    let perfName: String?
    @ViewBuilder let placeholder: () -> Placeholder
    @Environment(\.displayScale) private var displayScale
    /// Timing under `-next-perf-log` (`NEXTPERF image`); does nothing otherwise.
    @State private var perf = NextPerfImageLoad()

    init(
        url: URL?,
        targetSize: CGSize,
        contentMode: SwiftUI.ContentMode = .fill,
        onImageLoaded: (@MainActor @Sendable (UIImage) -> Void)? = nil,
        onDead: (@MainActor @Sendable () -> Void)? = nil,
        perfName: String? = nil,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.targetSize = targetSize
        self.contentMode = contentMode
        self.onImageLoaded = onImageLoaded
        self.onDead = onDead
        self.perfName = perfName
        self.placeholder = placeholder
    }

    var body: some View {
        let request = url.flatMap {
            AppImagePipeline.request(
                for: $0, points: targetSize, fit: contentMode == .fill ? .fill : .fit, scale: displayScale)
        }
        LazyImage(request: request) { state in
            if let image = state.image {
                picture(image)
            } else if let request, let early = AppImagePipeline.memoryImage(for: request) {
                picture(Image(uiImage: early.image))
            } else {
                placeholder()
            }
        }
        .pipeline(AppImagePipeline.shared)
        .onStart { [perf] _ in perf.started() }
        .onCompletion { [perf, targetSize, perfName] result in
            perf.finished(result, targetSize: targetSize, name: perfName)
            switch result {
            case let .success(response): onImageLoaded?(response.image)
            case let .failure(error): if AppImagePipeline.isDead(error) { onDead?() }
            }
        }
        .onAppear { [perf, perfName] in
            guard let request else { return }
            AppImagePipeline.record(request)
            if let perfName { perf.appeared(name: perfName, request: request) }
        }
        .onDisappear(perform: { [perf] in perf.disappeared() })
        // LazyImage reloads when its URL changes, not its decode size: a new size is a new view.
        .id(request.map { RequestIdentity(url: $0.url, thumbnail: $0.thumbnail) })
    }

    @ViewBuilder private func picture(_ image: Image) -> some View {
        if contentMode == .fill {
            Color.clear
                .overlay { image.resizable().scaledToFill() }
                .clipped()
        } else {
            image.resizable().scaledToFit()
        }
    }
}

extension AppImagePipeline {
    /// Whether a load failed because there is no picture to draw at the address: it is gone or
    /// refused, or is of a kind the app cannot decode. Being offline or a busy server is neither.
    static func isDead(_ error: Error) -> Bool {
        switch error as? ImagePipeline.Error {
        case .decoderNotRegistered?, .decodingFailed?, .dataIsEmpty?: return true
        case let .dataLoadingFailed(cause)?:
            guard case let .statusCodeUnacceptable(code)? = cause as? DataLoader.Error else { return false }
            return (400..<500).contains(code) && code != 408 && code != 429
        default: return false
        }
    }
}

private struct RequestIdentity: Hashable {
    var url: URL?
    var thumbnail: ImageRequest.ThumbnailOptions?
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

    /// What a view timed with `perfName` drew when it appeared, from the last card tap.
    func appeared(name: String, request: ImageRequest) {
        guard NextPerf.isLogging else { return }
        let shown = switch AppImagePipeline.memoryImage(for: request)?.exact {
        case true?: "picture"
        case false?: "standin"
        case nil: "placeholder"
        }
        NextPerf.event(
            "\(name).first", ms: NextPerf.elapsed(since: "bookmark.open.shell") ?? -1, detail: "shown=\(shown)")
    }

    func finished(_ result: Result<ImageResponse, Error>, targetSize: CGSize, name: String? = nil) {
        guard NextPerf.isLogging else { return }
        if let name, case .success = result {
            NextPerf.event("\(name).full", ms: NextPerf.elapsed(since: "bookmark.open.shell") ?? -1)
        }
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
