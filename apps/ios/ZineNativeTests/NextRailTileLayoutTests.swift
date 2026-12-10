import SwiftUI
import UIKit
import XCTest
@testable import ZineNative

/// Every tile on a Home rail is one height, and nothing a tile draws falls outside it.
@MainActor
final class NextRailTileLayoutTests: XCTestCase {
    private let url = URL(string: "https://example.invalid/tile")!

    private func item(_ id: String, kind: NextCardKind = .video, title: String?, description: String?,
                      minutes: Double?, body: String? = nil) -> NextCardItem {
        NextCardItem(id: id, kind: kind, url: url, title: title,
                     creator: .init(name: "Sharp Tech with a very long show name", handle: nil, avatarURL: nil),
                     description: description, body: body, pictureURL: nil, durationMinutes: minutes,
                     savedAt: Date(timeIntervalSince1970: 1_700_000_000), progress: nil)
    }

    private var items: [NextCardItem] {
        let long = "Why the Biggest Companies in the World Keep Getting Bigger, and What Regulators, "
            + "Founders and Everyone Else Should Do About It Before It Is Too Late For Anyone"
        let summary = "A long description that would happily run on for several lines if the tile let it, "
            + "and then some more words after that."
        return [
            item("one-line", title: "Short", description: summary, minutes: 92),
            item("one-line-no-description", kind: .article, title: "Working with designers", description: nil, minutes: 8),
            item("five-plus", title: long, description: summary, minutes: 92),
            item("no-description", title: long, description: nil, minutes: 12),
            item("no-duration", kind: .article, title: "Middling title that takes two lines",
                 description: summary, minutes: nil),
            item("post", kind: .post, title: nil, description: nil, minutes: nil, body: summary + summary),
        ]
    }

    private func tile(_ item: NextCardItem, scale: CGFloat) -> NextCardView {
        NextCardView(item: item, size: .tile, scale: scale, width: NextCardDesign.tileWidth * scale,
                     now: Date(timeIntervalSince1970: 1_700_100_000), open: { _, _ in })
    }

    func testEveryTileIsOneHeightAtPhoneAndWideScales() {
        for pageWidth: CGFloat in [390, 1000] {
            let scale = NextHomeLayout(pageWidth: pageWidth).tileScale
            let expected = NextCardDesign.tileHeight * scale
            for dynamicType: DynamicTypeSize in [.large, .accessibility5] {
                for item in items {
                    let host = UIHostingController(rootView: tile(item, scale: scale)
                        .environment(\.dynamicTypeSize, dynamicType))
                    let fitted = host.sizeThatFits(in: CGSize(width: 1000, height: 2000))
                    XCTAssertEqual(fitted.height, expected, accuracy: 0.5, "\(item.id) at \(pageWidth), \(dynamicType)")
                    XCTAssertEqual(fitted.width, NextCardDesign.tileWidth * scale, accuracy: 0.5, item.id)
                }
            }
        }
    }

    /// Drawn on a canvas taller than the tile, nothing may land below the tile's bottom edge.
    func testNothingIsDrawnBelowTheTile() throws {
        for pageWidth: CGFloat in [390, 1000] {
            let scale = NextHomeLayout(pageWidth: pageWidth).tileScale
            let width = NextCardDesign.tileWidth * scale, height = NextCardDesign.tileHeight * scale
            for dynamicType: DynamicTypeSize in [.large, .accessibility5] {
                for item in items {
                    let canvas = VStack(spacing: 0) {
                        tile(item, scale: scale)
                        Spacer(minLength: 0)
                    }
                    .frame(width: width, height: height + 120, alignment: .top)
                    .environment(\.dynamicTypeSize, dynamicType)
                    let renderer = ImageRenderer(content: canvas)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.cgImage, item.id)
                    let firstInk = try XCTUnwrap(Self.firstOpaqueRow(image, from: Int((height * 2).rounded(.up)) + 1))
                    XCTAssertEqual(firstInk, -1, "\(item.id) at \(pageWidth), \(dynamicType) draws below its tile")
                }
            }
        }
    }

    /// The reserved room for each text part holds as many lines as the system font draws there.
    func testReservedTextRoomHoldsItsLines() {
        for scale: CGFloat in [0.9, 0.95] {
            let title = UIFont.systemFont(ofSize: NextTileDesign.titleSize * scale, weight: .bold).lineHeight
            XCTAssertLessThanOrEqual(title * CGFloat(NextTileDesign.titleLines), NextTileDesign.title * scale)
            let summary = UIFont.systemFont(ofSize: NextTileDesign.summarySize * scale).lineHeight
            XCTAssertLessThanOrEqual(summary * CGFloat(NextTileDesign.summaryLines), NextTileDesign.summary * scale)
            let meta = UIFont.systemFont(ofSize: ZineNextTokens.TypeScale.meta.size * scale).lineHeight
            XCTAssertLessThanOrEqual(meta, NextTileDesign.footer * scale)
        }
    }

    /// A short title takes one line and gives the room it leaves to the description, so the creator
    /// sits right under it and the footer stays where it is.
    func testShortTitleGivesItsRoomToTheDescription() {
        for pageWidth: CGFloat in [390, 1000] {
            let scale = NextHomeLayout(pageWidth: pageWidth).tileScale
            let width = NextCardDesign.tileWidth * scale
            XCTAssertEqual(NextTileTitleMeasure.titleLines(of: "Working with designers", width: width, scale: scale), 1)
            XCTAssertEqual(NextTileTitleMeasure.titleLines(of: "The components of agent memory", width: width, scale: scale), 2)
            XCTAssertEqual(NextTileTitleMeasure.titleLines(of: items.first { $0.id == "five-plus" }?.title ?? "", width: width, scale: scale),
                           NextTileDesign.titleLines)
        }
        XCTAssertEqual(NextTileDesign.summaryLines(afterTitleLines: NextTileDesign.titleLines), NextTileDesign.summaryLines)
        XCTAssertEqual(NextTileDesign.summaryLines(afterTitleLines: 2), NextTileDesign.summaryLines + 1)
        XCTAssertEqual(NextTileDesign.summaryLines(afterTitleLines: 1), NextTileDesign.summaryLines + 2)
    }

    /// The first row at or after `from` holding a visible pixel, or -1 for none.
    private static func firstOpaqueRow(_ image: CGImage, from: Int) -> Int? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // The context's rows run top to bottom in memory.
        for row in max(0, from)..<height {
            for column in 0..<width where pixels[(row * width + column) * 4 + 3] > 8 {
                return row
            }
        }
        return -1
    }
}
