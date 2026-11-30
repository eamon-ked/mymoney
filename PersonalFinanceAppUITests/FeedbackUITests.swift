//
//  FeedbackUITests.swift
//  Nokael Money
//
//  The feedback page, opened from More. Nothing is sent. Made-up data only.
//

import XCTest

final class FeedbackUITests: XCTestCase {
    @MainActor
    func testWriteFeedback() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "-plus", "-tab", "more", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        let row = app.buttons["feedbackRow"]
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        let send = app.buttons["sendFeedback"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled, "Nothing to send yet")
        // A growing text box is a text view or a text field, depending on the iOS version
        let box = app.descendants(matching: .any)["feedbackText"].firstMatch
        box.tap()
        box.typeText("Please add a dark theme")
        let preview = app.staticTexts["feedbackPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(preview.label.contains("Please add a dark theme"), "Shows what goes in the email")
        XCTAssertTrue(send.isEnabled)
        // The keyboard away, to see the rest of the page
        app.swipeDown()
        app.swipeUp()
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "feedback"; shot.lifetime = .keepAlways
        add(shot)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("feedback.png"))
        }
    }
}
