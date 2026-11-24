//
//  PlainScreensShots.swift
//  Nokael Money
//
//  Screenshots of the new setup check, the Start here card and the goal screens,
//  written to SHOTS_DIR. Made-up and demo data only. Skipped unless SHOTS_DIR is set
//  (TEST_RUNNER_SHOTS_DIR=/path on the xcodebuild command line).
//

import XCTest

final class PlainScreensShots: XCTestCase {
    private var app: XCUIApplication!
    private var dir = ""

    override func setUpWithError() throws {
        dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? ""
        try XCTSkipIf(dir.isEmpty, "Only when taking the screenshots")
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func shot(_ name: String) {
        sleep(1)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testSetupAndStartHere() {
        app.launchArguments = ["-uiTesting", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        app.buttons["getStarted"].tap()
        XCTAssertTrue(app.buttons["continue"].waitForExistence(timeout: 5))
        app.buttons["continue"].tap()
        XCTAssertTrue(app.buttons["enterBalance"].waitForExistence(timeout: 5))
        app.buttons["enterBalance"].tap()
        let field = app.textFields["openingBalance"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1500")
        shot("1-setup-balance")
        app.buttons["saveAccount"].tap()
        XCTAssertTrue(app.buttons["finish"].waitForExistence(timeout: 5))
        shot("2-is-this-right")
        app.buttons["finish"].tap()
        let gotIt = app.buttons["Got it"]
        if gotIt.waitForExistence(timeout: 4) { gotIt.tap() }
        XCTAssertTrue(app.buttons["startHereNext"].waitForExistence(timeout: 8))
        shot("3-home-start-here")
        app.buttons["startHereSteps"].firstMatch.tap()
        shot("4-all-steps")
    }

    func testWording() {
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        sleep(2)
        shot("9-home-words")
        app.descendants(matching: .any)["safeToSpend"].firstMatch.tap()
        sleep(1)
        shot("10-breakdown")
        app.swipeUp(velocity: .slow)
        shot("10b-breakdown-lower")
    }

    /// Short of money, Listen on the breakdown, and Listen and Watch how in Help
    func testEasyToRead() {
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        sleep(2)
        app.descendants(matching: .any)["safeToSpend"].firstMatch.tap()
        let week = app.buttons["7 days"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        week.tap()
        shot("20-breakdown-listen")
        app.buttons["Close"].firstMatch.tap()
        shot("21-home-short")
        app.descendants(matching: .any)["safeToSpend"].firstMatch.tap()
        app.buttons["Until payday"].tap()
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Help"].firstMatch.tap()
        let topic = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add a bill or expected income'")).firstMatch
        for _ in 0..<6 where !(topic.exists && topic.isHittable) { app.swipeUp(velocity: .slow) }
        topic.tap()
        XCTAssertTrue(app.buttons["watchHow"].waitForExistence(timeout: 5), "Help has the video")
        shot("22-help-listen-watch")
        app.buttons["watchHow"].tap()
        sleep(3)
        shot("23-video")
        app.buttons["closeVideo"].tap()
    }

    /// A file that isn't a statement: the app says why, and what to do
    func testStatementTrouble() {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/not-a-statement.csv")
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-tab", "accounts", "-importSample", file.path,
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        let account = app.staticTexts["Everyday Current"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        account.tap()
        let more = app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex
            .first { $0.isHittable && $0.frame.minY < 500 }
        more?.tap()
        app.buttons["Import a statement"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["importReason"].waitForExistence(timeout: 8), "Says why")
        shot("30-statement-trouble")
        let report = app.buttons["sendImportReport"]
        for _ in 0..<4 where !(report.exists && report.isHittable) { app.swipeUp(velocity: .slow) }
        report.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reportText"].waitForExistence(timeout: 5), "Shows the report")
        shot("31-report")
        app.swipeUp(velocity: .slow)
        shot("32-report-lower")
    }

    func testLoanPayExtra() {
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-tab", "accounts", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        let loan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Car loan'")).firstMatch
        XCTAssertTrue(loan.waitForExistence(timeout: 8))
        loan.tap()
        let choice = app.buttons["extraChoice"].firstMatch
        for _ in 0..<8 where !(choice.exists && choice.isHittable) { app.swipeUp(velocity: .slow) }
        shot("11-loan-payoff")
        app.buttons.matching(identifier: "extraChoice").element(boundBy: 1).tap()
        sleep(1)
        let result = app.staticTexts["extraResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 3), "Says how much sooner")
        app.swipeUp(velocity: .slow)
        shot("12-loan-pay-more")
    }

    func testGoals() {
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-tab", "budget", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launch()
        sleep(2)
        let add = app.buttons["Add savings"]
        for _ in 0..<10 where !(add.exists && add.isHittable) { app.swipeUp(velocity: .slow) }
        shot("5-savings-list")
        add.tap()
        app.buttons["Savings goal"].firstMatch.tap()
        XCTAssertTrue(app.textFields["goalName"].waitForExistence(timeout: 5))
        shot("6-goal-form")
        app.swipeUp(velocity: .slow)
        shot("6b-goal-form-lower")
        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() } else { app.swipeDown(velocity: .fast) }
        sleep(1)
        let goal = app.buttons.matching(NSPredicate(format: "label CONTAINS 'payday' OR label CONTAINS 'a month'")).firstMatch
        if goal.waitForExistence(timeout: 3) { goal.tap() }
        XCTAssertTrue(app.buttons["addToGoal"].waitForExistence(timeout: 5))
        shot("7-goal-page")
        app.buttons["addToGoal"].tap()
        XCTAssertTrue(app.buttons["saveGoalMoney"].waitForExistence(timeout: 5))
        shot("8-add-to-goal")
    }
}
