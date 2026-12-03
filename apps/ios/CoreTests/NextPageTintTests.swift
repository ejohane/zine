import Foundation
import XCTest
@testable import ZineCore

final class NextPageTintTests: XCTestCase {
    private func pixels(_ colours: (UInt8, UInt8, UInt8, Int)...) -> [UInt8] {
        colours.flatMap { r, g, b, count in Array(repeating: [r, g, b, 255], count: count).flatMap { $0 } }
    }

    /// WCAG relative luminance.
    private func luminance(_ colour: NextPageTint.Color) -> Double {
        let channels = [colour.red, colour.green, colour.blue].map { value -> Double in
            let v = Double(value) / 255
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    func testNeutralIsTheWebNearBlack() {
        XCTAssertEqual(NextPageTint.neutral.hex, "#141416")
    }

    func testABlackAndWhiteAvatarGivesTheNeutralNearBlack() {
        XCTAssertEqual(
            NextPageTint.tint(fromRGBA: pixels((0, 0, 0, 800), (255, 255, 255, 200), (90, 90, 90, 24))),
            NextPageTint.neutral)
        XCTAssertEqual(NextPageTint.tint(fromRGBA: []), NextPageTint.neutral)
    }

    func testAFewColouredPixelsAreNotEnough() {
        XCTAssertEqual(NextPageTint.tint(fromRGBA: pixels((0, 0, 0, 950), (220, 30, 30, 50))), NextPageTint.neutral)
    }

    func testSeeThroughPixelsCountTowardsTheTotal() {
        // 100 opaque red pixels among 1,200 see-through ones: under 8% coloured.
        let clear: [UInt8] = Array(repeating: [UInt8]([220, 30, 30, 0]), count: 1200).flatMap { $0 }
        XCTAssertEqual(NextPageTint.tint(fromRGBA: pixels((220, 30, 30, 100)) + clear), NextPageTint.neutral)
        XCTAssertNotEqual(NextPageTint.tint(fromRGBA: pixels((220, 30, 30, 100))), NextPageTint.neutral)
    }

    func testTheCommonestHueWinsAndIsDarkEnoughForWhiteText() {
        let tint = NextPageTint.tint(fromRGBA: pixels((120, 40, 200, 600), (240, 200, 40, 200), (0, 0, 0, 224)))
        XCTAssertGreaterThan(tint.blue, tint.red)
        XCTAssertGreaterThan(tint.red, tint.green)
        XCTAssertGreaterThan(1.05 / (luminance(tint) + 0.05), 7)
    }

    func testATieGoesToTheHueSeenFirst() {
        let blueFirst = NextPageTint.tint(fromRGBA: pixels((40, 40, 200, 100), (200, 40, 40, 100)))
        XCTAssertGreaterThan(blueFirst.blue, blueFirst.red)
        let redFirst = NextPageTint.tint(fromRGBA: pixels((200, 40, 40, 100), (40, 40, 200, 100)))
        XCTAssertGreaterThan(redFirst.red, redFirst.blue)
    }

    func testRedsEitherSideOfZeroAreOneHue() {
        let tint = NextPageTint.tint(fromRGBA: pixels((230, 30, 40, 500), (230, 40, 30, 500)))
        XCTAssertGreaterThan(Int(tint.red), Int(tint.green) * 2)
        XCTAssertGreaterThan(Int(tint.red), Int(tint.blue) * 2)
    }

    func testHSLMatchesTheWebRounding() {
        XCTAssertEqual(NextPageTint.color(hue: 0, saturation: 1, lightness: 0.5).hex, "#FF0000")
        XCTAssertEqual(NextPageTint.color(hue: 2.0 / 3, saturation: 0.55, lightness: 0.22).hex, "#191957")
        XCTAssertEqual(NextPageTint.color(hue: 0.5, saturation: 0, lightness: 0.22).hex, "#383838")
    }
}
