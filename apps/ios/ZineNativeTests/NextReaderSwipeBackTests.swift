import XCTest
@testable import ZineNative

@MainActor
final class NextReaderSwipeBackTests: XCTestCase {
    func testLettingGoPastTheMiddleOrWithAFlickGoesBack() {
        XCTAssertTrue(NextReaderSwipeBack.closes(x: 220, velocity: 0, width: 400))
        XCTAssertTrue(NextReaderSwipeBack.closes(x: 60, velocity: 900, width: 400))
        XCTAssertFalse(NextReaderSwipeBack.closes(x: 150, velocity: 0, width: 400))
        XCTAssertFalse(NextReaderSwipeBack.closes(x: 220, velocity: -600, width: 400), "Flicked back to the left")
        XCTAssertFalse(NextReaderSwipeBack.closes(x: 0, velocity: 5000, width: 400), "Cancelled")
    }
}
