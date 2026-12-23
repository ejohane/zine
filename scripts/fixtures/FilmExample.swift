import XCTest

/// Copy this for `scripts/sim-film` and change the steps. It uses a Debug fixture, so no sign-in.
final class Film: XCTestCase {
    func testFilm() {
        let app = XCUIApplication(bundleIdentifier: "app.zine.native")
        app.launchArguments = ["-screenshot-next-library-fixture"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        sleep(2)
        app.swipeUp()
        sleep(1)
        app.swipeDown()
        sleep(1)
    }
}
