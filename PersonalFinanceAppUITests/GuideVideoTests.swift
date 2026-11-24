//
//  GuideVideoTests.swift
//  Nokael Money
//
//  Slow, captioned walk-throughs of the user guide's topics, for recording the
//  how-to videos. Each prints "GUIDE|<time>|<kind>|<x>|<y>|<text>" lines: a caption
//  to show, or a tap at a point. Demo data only. Skipped unless GUIDE_VIDEOS is set
//  (TEST_RUNNER_GUIDE_VIDEOS=1 on the xcodebuild command line).
//

import XCTest

final class GuideVideoTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GUIDE_VIDEOS"] != nil, "Only when recording the guide videos")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-screenshots", "-noPlus", "-AppleLocale", "en_US"]
    }

    // MARK: Helpers

    private func log(_ kind: String, _ point: CGPoint = CGPoint(x: -1, y: -1), _ text: String = "") {
        print("GUIDE|\(Date().timeIntervalSince1970)|\(kind)|\(Int(point.x))|\(Int(point.y))|\(text)")
    }

    private func start() {
        app.launch()
        sleep(3)
        log("start")
    }

    /// A caption, then time to read it
    private func say(_ text: String, hold: Double = 2.2) {
        log("caption", .zero, text)
        pause(hold)
    }

    private func pause(_ s: Double) { usleep(UInt32(s * 1_000_000)) }

    private func tap(_ el: XCUIElement, _ what: String) {
        for _ in 0..<6 where !(el.exists && el.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(el.waitForExistence(timeout: 5), "No \(what)")
        let f = el.frame
        log("tap", CGPoint(x: f.midX, y: f.midY))
        el.tap()
        pause(1.2)
    }

    /// Types one key at a time, so it reads like a person typing
    private func typeSlowly(_ text: String) {
        for ch in text { app.typeText(String(ch)); pause(0.12) }
    }

    /// A tab in the bar at the bottom, not a same-named button on the screen
    private func tabButton(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            .first { $0.isHittable && $0.frame.minY > 700 } ?? app.buttons[name].firstMatch
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private func closeKeyboard() {
        let done = app.toolbars.buttons["Done"]
        if done.waitForExistence(timeout: 1) { done.tap() } else if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        // A text keyboard has no Done bar: use its own return key
        if app.keyboards.firstMatch.exists,
           let key = ["Return", "return", "Done", "done", "Next", "next"].first(where: { app.keyboards.buttons[$0].exists }) {
            app.keyboards.buttons[key].tap()
        }
        pause(0.6)
    }

    private func end() {
        pause(3)
        log("end")
    }

    // MARK: Videos

    func testAddAnExpense() {
        start()
        say("Spent some money? Add it in a few taps.", hold: 2.6)
        say("Tap + at the bottom right")
        tap(app.buttons["globalAdd"], "+")
        say("Choose Add Expense")
        tap(app.buttons["Add Expense"], "Add Expense")
        say("Type the amount")
        typeSlowly("24.50")
        pause(0.8)
        say("Write what it was for")
        tap(app.textFields["memoField"], "What was it for")
        typeSlowly("Weekly groceries")
        closeKeyboard()
        say("Pick a category")
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        tap(menu, "Category")
        tap(app.buttons["Groceries"].firstMatch, "Groceries")
        say("Tap Save transaction")
        tap(app.buttons["saveEntry"], "Save")
        say("Done. Safe to spend updates straight away.", hold: 3)
        end()
    }

    func testSafeToSpend() {
        start()
        say("The big number on Home is Safe to spend.", hold: 2.8)
        say("It's the money you can spend until payday, after your bills.", hold: 3.4)
        say("Tap View breakdown to see how it's worked out")
        tap(button("View breakdown"), "View breakdown")
        say("Start with the money in your everyday accounts", hold: 2.8)
        app.swipeUp(velocity: .slow)
        pause(0.8)
        say("Then take away bills, money put aside and your budget", hold: 3.4)
        app.swipeUp(velocity: .slow)
        pause(0.8)
        say("What's left, you can spend.", hold: 3)
        end()
    }

    func testPlanYourBudget() {
        start()
        say("Plan how much to spend each month.", hold: 2.6)
        say("Open the Budget tab")
        tap(tabButton("Budget"), "Budget tab")
        say("Tap a category, like Groceries")
        tap(app.staticTexts["Groceries"].firstMatch, "Groceries")
        say("Enter how much you plan to spend this month")
        let field = app.textFields["allocationField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        tap(field, "Amount")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        typeSlowly("800")
        closeKeyboard()
        say("The bar shows what's left as you spend.", hold: 2.6)
        tap(app.buttons["Close"].firstMatch, "Close")
        say("Next month, you can copy this plan.", hold: 3)
        end()
    }

    func testAddABill() {
        start()
        say("Add a bill once. The app keeps money ready for it.", hold: 3)
        say("Open the Bills tab")
        tap(tabButton("Bills"), "Bills tab")
        say("Tap + and choose Add Bill")
        tap(app.buttons["globalAdd"], "+")
        tap(app.buttons["Add Bill"], "Add Bill")
        say("Type the amount")
        typeSlowly("60")
        pause(0.6)
        say("Give it a name")
        tap(app.textFields["billName"], "Bill name")
        typeSlowly("Internet")
        closeKeyboard()
        say("Check the date and how often it repeats", hold: 2.8)
        say("Tap Add bill")
        tap(app.buttons["saveBill"], "Save")
        say("The app keeps its money back before it's due.", hold: 3)
        end()
    }

    func testImportAStatement() {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/guide-statement.csv")
        app.launchArguments += ["-importSample", file.path]
        start()
        say("Bring in a whole bank statement at once.", hold: 2.8)
        say("First, get it from your bank as a CSV or PDF file", hold: 2.8)
        say("Open Accounts")
        tap(tabButton("Accounts"), "Accounts tab")
        say("Tap the account it's for")
        tap(app.staticTexts["Everyday Current"].firstMatch, "Everyday Current")
        say("Tap More, then Import a statement")
        // The account's own More, not the tab bar's under the sheet
        let more = app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex
            .first { $0.isHittable && $0.frame.minY < 500 }
        XCTAssertNotNil(more, "No More on the account")
        if let more { tap(more, "More") }
        tap(app.buttons["Import a statement"].firstMatch, "Import a statement")
        say("Choose the file. It stays on your iPhone.", hold: 3.2)
        say("Check the rows, then tap Add")
        let add = app.buttons["addImported"]
        XCTAssertTrue(add.waitForExistence(timeout: 8), "The rows are listed")
        tap(add, "Add")
        say("Done. Rows you already had are not added twice.", hold: 2.4)
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 3) { tap(done, "Done") }
        pause(1)
        end()
    }
}
