import XCTest

final class NewsletterInteractionTests: XCTestCase {
    @MainActor
    private func searchFixture(downloaded: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--newsletter-interaction-tests"]
        if downloaded { app.launchArguments.append("--downloaded-epub") }
        app.launch()
        app.buttons["Show Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("fixture\n")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Interaction fixture'")).firstMatch.waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    func testLongPressDoesNotDownloadAndMenuStaysOpen() {
        let app = searchFixture()
        for duration in [0.51, 0.6, 1.0] {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Interaction fixture'")).firstMatch.press(forDuration: duration)
            let source = app.buttons["Open Source"]
            XCTAssertTrue(source.waitForExistence(timeout: 3))
            let disappears = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: source)
            disappears.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for: [disappears], timeout: 1), .completed)
            XCTAssertEqual(app.staticTexts["download-counts"].label, "epubs: 0, sources: 0")
            XCTAssertTrue(source.isHittable)
            app.staticTexts["download-counts"].tap()
        }
    }

    @MainActor
    func testLongPressDownloadedResultKeepsMenuWithoutOpeningReader() {
        let app = searchFixture(downloaded: true)
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Interaction fixture'"))
            .firstMatch.press(forDuration: 0.6)
        let source = app.buttons["Open Source"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertTrue(source.isHittable)
        source.tap()
        XCTAssertTrue(app.navigationBars["-910001"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    @MainActor
    func testOpenSourcePresentsAfterDownloadAndWhenAlreadyDownloaded() {
        let app = searchFixture()
        for _ in 0..<2 {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Interaction fixture'")).firstMatch.press(forDuration: 1)
            let source = app.buttons["Open Source"]
            XCTAssertTrue(source.waitForExistence(timeout: 3))
            source.tap()
            let preview = app.navigationBars["-910001"]
            XCTAssertTrue(preview.waitForExistence(timeout: 5), app.debugDescription)
            app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"].tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Interaction fixture'")).firstMatch.waitForExistence(timeout: 3))
        }
        XCTAssertEqual(app.staticTexts["download-counts"].label, "epubs: 0, sources: 1")
    }
}
