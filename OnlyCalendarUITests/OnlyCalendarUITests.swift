import XCTest

final class OnlyCalendarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndShowsTodayButton() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["回到今天"].waitForExistence(timeout: 5))
    }
}
