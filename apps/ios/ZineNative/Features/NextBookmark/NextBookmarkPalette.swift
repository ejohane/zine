import Nuke
import os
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
///
/// All of it runs off the main thread, from a small (64 px) decode of the picture. Colours are
/// kept by picture address in memory and in a small file under Caches, so a page opened again,
/// even after a relaunch, has its colour at its first frame. `prewarm` starts a read early: the
/// card's tap does (from the card's avatar), and Home may for cards on screen.
enum NextBookmarkTintReader {
    private struct State {
        /// Colours already read, by picture address; nil until the file has been read. Failures
        /// are not kept, so they are tried again.
        var colours: [String: NextPageTint.Color]?
        var reads: [URL: Task<NextPageTint.Color?, Never>] = [:]
        var saving = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())
    /// At most this many colours are kept.
    private static let limit = 600

    private static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "ZineNative/page-colours.json")
    }

    /// The colour already known for a picture. The first call reads the file (a few KB).
    static func cached(_ url: URL) -> NextPageTint.Color? {
        state.withLock { state in
            loadIfNeeded(&state)
            return state.colours?[url.absoluteString]
        }
    }

    /// Starts reading a picture's colour, unless it is known or on its way.
    static func prewarm(_ url: URL?) {
        guard let url, cached(url) == nil else { return }
        Task.detached(priority: .userInitiated) { _ = await tint(for: url) }
    }

    static func tint(for url: URL) async -> NextPageTint.Color? {
        if let known = cached(url) {
            NextPerf.event("tint.read", ms: 0, detail: "cache=hit")
            return known
        }
        let read = state.withLock { state in
            if let running = state.reads[url] { return running }
            let started = Task.detached(priority: .userInitiated) { await read(url) }
            state.reads[url] = started
            return started
        }
        let value = await read.value
        let save = state.withLock { state -> Bool in
            state.reads[url] = nil
            guard let value, state.colours?[url.absoluteString] != value else { return false }
            if (state.colours?.count ?? 0) >= limit { state.colours?.removeAll() }
            state.colours?[url.absoluteString] = value
            guard !state.saving else { return false }
            state.saving = true
            return true
        }
        if save { scheduleSave() }
        return value
    }

    /// Forgets every colour (sign-out).
    static func removeAll() {
        state.withLock { $0.colours = [:] }
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private static func read(_ url: URL) async -> NextPageTint.Color? {
        let start = NextPerf.now()
        var request = ImageRequest(url: url, priority: .high)
        request.thumbnail = ImageRequest.ThumbnailOptions(maxPixelSize: 64)
        guard let image = try? await AppImagePipeline.shared.image(for: request) else { return nil }
        let loaded = NextPerf.now()
        guard let bytes = rgba(of: image) else { return nil }
        let drawn = NextPerf.now()
        let tint = NextPageTint.tint(fromRGBA: bytes)
        // `thread` on the line says where the pixels were drawn and read.
        NextPerf.event("tint.read", ms: NextPerf.now() - start, detail: String(
            format: "cache=miss load=%.1f draw=%.1f hue=%.1f px=%dx%d", loaded - start, drawn - loaded,
            NextPerf.now() - drawn, image.cgImage?.width ?? 0, image.cgImage?.height ?? 0))
        return tint
    }

    private static func loadIfNeeded(_ state: inout State) {
        guard state.colours == nil else { return }
        var colours: [String: NextPageTint.Color] = [:]
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([String: [UInt8]].self, from: data) {
            for (key, rgb) in stored where rgb.count == 3 {
                colours[key] = NextPageTint.Color(red: rgb[0], green: rgb[1], blue: rgb[2])
            }
        }
        state.colours = colours
    }

    /// Writes the colours a moment after a new one, off the main thread.
    private static func scheduleSave() {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(1))
            let colours = state.withLock { state -> [String: NextPageTint.Color] in
                state.saving = false
                return state.colours ?? [:]
            }
            guard let fileURL else { return }
            let stored = colours.mapValues { [$0.red, $0.green, $0.blue] }
            guard let data = try? JSONEncoder().encode(stored) else { return }
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// The picture drawn into a 32×32 sRGB bitmap, stretched as a canvas `drawImage` does.
    static func rgba(of image: UIImage) -> [UInt8]? {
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

/// Reads, once per cover, whether it carries black bars (`NextBookmarkLetterbox`) and its shape,
/// off the main thread from a small decode, and keeps the answer for the session.
enum NextBookmarkLetterboxReader {
    struct Cover: Equatable, Sendable {
        /// The share of the height each bar takes; 0 for none.
        var bars: Double
        /// Width over height.
        var aspect: Double

        static let plain = Cover(bars: 0, aspect: 1)
    }

    private static let known = OSAllocatedUnfairLock(initialState: [URL: Cover]())

    static func cached(_ url: URL) -> Cover? { known.withLock { $0[url] } }

    static func cover(for url: URL) async -> Cover {
        if let value = cached(url) { return value }
        let value = await Task.detached(priority: .userInitiated) { () -> Cover in
            var request = ImageRequest(url: url, priority: .high)
            request.thumbnail = ImageRequest.ThumbnailOptions(maxPixelSize: 96)
            guard let image = try? await AppImagePipeline.shared.image(for: request),
                  image.size.height > 0,
                  let rgba = NextBookmarkTintReader.rgba(of: image)
            else { return .plain }
            return Cover(
                bars: NextBookmarkLetterbox.barFraction(rgba: rgba),
                aspect: Double(image.size.width / image.size.height))
        }.value
        known.withLock { $0[url] = value }
        return value
    }
}
