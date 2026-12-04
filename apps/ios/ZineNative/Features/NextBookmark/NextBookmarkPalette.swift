import SwiftUI
import UIKit

private typealias Ember = ZineNextTokens.Colors

/// The bookmark page's colours. Neutral is the Ember tokens, following day and night. Tinted is
/// the web's `:root[data-bookmark]` block: white on the creator's colour, dark in day and night.
/// The whites, black and orange below are that block's values and live only here.
struct NextBookmarkPalette: Equatable {
    let mode: NextBookmarkPaletteMode

    var isTinted: Bool { if case .tinted = mode { true } else { false } }

    /// The page background. Tinted, it is the creator's colour.
    var canvas: Color {
        switch mode {
        case .neutral: Ember.canvas
        case let .tinted(tint): Self.color(tint)
        }
    }

    var ink: Color { isTinted ? .white : Ember.ink }
    var muted: Color { isTinted ? .white.opacity(0.72) : Ember.muted }
    var outline: Color { isTinted ? .white.opacity(0.4) : Ember.outline }
    var line: Color { isTinted ? .white.opacity(0.16) : Ember.line }
    var bubble: Color { isTinted ? .white.opacity(0.14) : Ember.bubble }
    /// The band under the first screen: a darker strip of the same colour.
    var band: Color { isTinted ? .black.opacity(0.24) : Ember.ink.opacity(0.05) }
    /// A faint light behind the artwork on a tinted page, so the feathered picture glows out of
    /// the page colour. Nothing on a neutral page, where the picture keeps a clean edge.
    var glow: Color { isTinted ? .white.opacity(0.10) : .clear }
    /// The circle behind a person's initials: a soft grey gradient of the page's ink.
    var avatarFill: LinearGradient {
        LinearGradient(
            colors: [ink.opacity(isTinted ? 0.30 : 0.20), ink.opacity(isTinted ? 0.14 : 0.09)],
            startPoint: .top, endPoint: .bottom)
    }
    var accentText: Color { isTinted ? Self.tintedAccent : Ember.accentText }
    var accent: Color { isTinted ? Self.tintedAccent : Ember.accent }

    /// `#FF6A1F`, the accent on a tinted page.
    private static let tintedAccent = Color(.sRGB, red: 1, green: 0x6A / 255, blue: 0x1F / 255, opacity: 1)

    static func color(_ tint: NextPageTint.Color) -> Color {
        Color(.sRGB, red: Double(tint.red) / 255, green: Double(tint.green) / 255,
              blue: Double(tint.blue) / 255, opacity: 1)
    }
}

/// Reads the page colour from a picture, as the web's `readTint`: the picture squeezed into a
/// 32×32 canvas, its straight-alpha RGBA bytes, then `NextPageTint.tint(fromRGBA:)`.
@MainActor
enum NextBookmarkTintReader {
    /// Colours already read, by picture address. Failures are not kept, so they are tried again.
    private static var cache: [URL: NextPageTint.Color] = [:]

    static func cached(_ url: URL) -> NextPageTint.Color? { cache[url] }

    static func tint(for url: URL) async -> NextPageTint.Color? {
        if let known = cache[url] {
            NextPerf.event("tint.read", ms: 0, detail: "cache=hit")
            return known
        }
        let start = NextPerf.now()
        guard let image = try? await AppImagePipeline.shared.image(for: url) else { return nil }
        let loaded = NextPerf.now()
        guard let bytes = rgba(of: image) else { return nil }
        let drawn = NextPerf.now()
        let tint = NextPageTint.tint(fromRGBA: bytes)
        cache[url] = tint
        // `thread` on the line says where the pixels were drawn and read.
        NextPerf.event("tint.read", ms: NextPerf.now() - start, detail: String(
            format: "cache=miss load=%.1f draw=%.1f hue=%.1f px=%dx%d", loaded - start, drawn - loaded,
            NextPerf.now() - drawn, image.cgImage?.width ?? 0, image.cgImage?.height ?? 0))
        return tint
    }

    /// The picture drawn into a 32×32 sRGB bitmap, stretched as a canvas `drawImage` does.
    nonisolated static func rgba(of image: UIImage) -> [UInt8]? {
        guard let cgImage = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = NextBookmarkPixels.side
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let drew = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: space, bitmapInfo: info)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drew ? NextBookmarkPixels.unpremultiplied(pixels) : nil
    }
}
