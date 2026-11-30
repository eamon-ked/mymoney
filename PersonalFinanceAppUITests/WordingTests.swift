//
//  WordingTests.swift
//  Nokael Money
//
//  The approved words, checked on screen. Other tests find controls by identifier;
//  these make sure the words people read don't drift back ("Record payment", "Privacy Mode").
//  Runs on the demo household, which is made up.
//

import XCTest

final class WordingTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String]) {
        app.launchArguments = arguments + ["-AppleLocale", "en_AE"]
        app.launch()
    }

    private func labelled(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func shows(_ text: String, _ why: String) {
        let el = labelled(text)
        for _ in 0..<6 where !el.exists { app.swipeUp() }
        XCTAssertTrue(el.waitForExistence(timeout: 5), why)
    }

    private func doesNotShow(_ text: String) {
        XCTAssertFalse(labelled(text).exists, "Old wording still on screen: \(text)")
    }

    @MainActor
    func testHome() {
        launch(["-demoData", "-plus"])
        // The plural "1 automatic item / 3 automatic items" is checked in the unit tests (WordingPluralTests),
        // since the demo household has none waiting
        shows("To do", "Home's To do list")
        doesNotShow("automatic entr")
        let eye = app.buttons["Hide amounts"].firstMatch
        XCTAssertTrue(eye.waitForExistence(timeout: 5), "The eye on Home")
        doesNotShow("Privacy Mode")
    }

    @MainActor
    func testSafeToSpendBreakdown() {
        launch(["-demoData", "-plus"])
        let open = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "View breakdown")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "View breakdown on Home")
        open.tap()
        shows("Your ordinary budget isn't taken off again", "The breakdown says the budget isn't taken off twice")
        shows("Only categories you've chosen to keep aside are taken off", "…and which categories are")
        doesNotShow("taken away a second time")
    }

    @MainActor
    func testAccountsTab() {
        launch(["-demoData", "-plus", "-tab", "accounts"])
        shows("Total after debts", "The total at the top of Accounts")
        doesNotShow("Net worth")
    }

    /// Paying the car loan is "Add payment" (Mark as paid is only for bills), and says no bank payment is sent
    @MainActor
    func testPayACardOrLoan() {
        launch(["-demoData", "-plus", "-tab", "accounts"])
        let loan = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Car loan")).firstMatch
        for _ in 0..<6 where !(loan.exists && loan.isHittable) { app.swipeUp() }
        loan.tap()
        app.buttons["payDebt"].tap()
        shows("Only interest and fees count as new spending", "Says what counts as spending")
        shows("No bank payment is sent", "Says no money leaves the bank")
        let save = app.buttons["recordDebtPayment"].firstMatch
        for _ in 0..<6 where !(save.exists && save.isHittable) { app.swipeUp() }
        XCTAssertEqual(save.label, "Add payment")
        doesNotShow("Record payment")
    }

    /// Moving the car loan to Closed accounts says what happens, then it can be reopened
    @MainActor
    func testAccountPageCloseAndReopen() {
        launch(["-demoData", "-plus", "-tab", "accounts"])
        let loan = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Car loan")).firstMatch
        for _ in 0..<6 where !(loan.exists && loan.isHittable) { app.swipeUp() }
        loan.tap()
        app.buttons["accountMore"].firstMatch.tap()
        let close = app.buttons["closeAccount"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "Move to closed accounts in More")
        XCTAssertEqual(close.label, "Move to closed accounts")
        close.tap()
        shows("removes that debt from your total", "The warning says the debt leaves the total")
        shows("nothing is closed outside the app", "…and that nothing outside the app is closed")
        shows("You can reopen it later", "…and that it can be reopened")
        doesNotShow("Archiving")
        app.buttons["confirmCloseAccount"].firstMatch.tap()
        sleep(1)
        // It now waits under Closed accounts on the Accounts tab
        if !app.buttons["accountMore"].exists {
            if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
            app.buttons["Accounts"].firstMatch.tap()
            let closed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Closed accounts")).firstMatch
            for _ in 0..<8 where !(closed.exists && closed.isHittable) { app.swipeUp() }
            XCTAssertTrue(closed.waitForExistence(timeout: 5), "The Closed accounts section")
            closed.tap()
            let closedLoan = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Car loan")).firstMatch
            for _ in 0..<6 where !(closedLoan.exists && closedLoan.isHittable) { app.swipeUp() }
            closedLoan.tap()
        }
        shows("Closed", "The page says the account is closed")
        doesNotShow("Archived")
        app.buttons["accountMore"].firstMatch.tap()
        let reopen = app.buttons["reopenAccount"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 5), "Reopen account in More")
        XCTAssertEqual(reopen.label, "Reopen account")
        reopen.tap()
    }

    /// The Bills tab says nothing is sent, and a bill is "Mark as paid"
    @MainActor
    func testBillsTabAndBillPage() {
        launch(["-demoData", "-plus", "-tab", "bills"])
        shows("No money is sent", "The Bills tab footnote")
        doesNotShow("No bank payment is initiated")
        let rent = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Rent")).firstMatch
        for _ in 0..<6 where !(rent.exists && rent.isHittable) { app.swipeUp() }
        rent.tap()
        let paid = app.buttons["markBillPaid"].firstMatch
        XCTAssertTrue(paid.waitForExistence(timeout: 5), "The bill's main button")
        XCTAssertTrue(paid.label.contains("Mark as paid"), "Reads Mark as paid, not \(paid.label)")
        XCTAssertFalse(app.buttons["Record payment"].exists, "Old button wording")
        // The footnote names the real button
        shows("Tap Mark as paid only after you've paid.", "The bill page footnote")
        doesNotShow("Record payments you've already made")
    }

    /// A category's page says a budget is a plan, not money set aside
    @MainActor
    func testCategoryPage() {
        launch(["-demoData", "-plus", "-tab", "budget"])
        let groceries = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Groceries")).firstMatch
        for _ in 0..<6 where !(groceries.exists && groceries.isHittable) { app.swipeUp() }
        groceries.tap()
        shows("Your budget is a plan, not money set aside", "The category page footnote")
        doesNotShow("separate from available cash")
        doesNotShow("Overspent last month")
    }

    /// A savings goal says the money stays in its account and isn't in Safe to spend
    @MainActor
    func testSavingsGoalPage() {
        launch(["-demoData", "-plus", "-tab", "budget"])
        let goal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Japan trip")).firstMatch
        for _ in 0..<8 where !(goal.exists && goal.isHittable) { app.swipeUp() }
        goal.tap()
        shows("It won't count in Safe to spend", "The goal page footnote")
        doesNotShow("A goal only marks it")
    }

    /// Adding a transfer: the button and the note say what a transfer is, in plain words
    @MainActor
    func testAddATransfer() {
        launch(["-demoData", "-plus"])
        app.buttons["globalAdd"].tap()
        let expense = app.buttons["Add Expense"]
        XCTAssertTrue(expense.waitForExistence(timeout: 5), "The + menu opens")
        expense.tap()
        let transfer = app.buttons["Transfer"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 5), "The form offers Transfer")
        transfer.tap()
        shows("Paying a card or loan, or money lent and paid back, counts too", "The transfer note")
        let save = app.buttons["saveEntry"].firstMatch
        for _ in 0..<6 where !(save.exists && save.isHittable) { app.swipeUp() }
        XCTAssertEqual(save.label, "Add a transfer")
        doesNotShow("Record transfer")
    }

    /// Activity's search says "items", and an empty search says so plainly
    @MainActor
    func testActivitySearch() {
        launch(["-demoData", "-plus", "-tab", "more"])
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Activity")).firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        let search = app.textFields["Search items..."].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The search field says items")
        search.tap()
        search.typeText("zzqq")
        shows("No matching items", "An empty search")
        doesNotShow("No matching transactions")
    }

    /// The page behind "Total after debts" no longer says net worth anywhere
    @MainActor
    func testTotalAfterDebtsPage() {
        launch(["-demoData", "-plus", "-tab", "accounts"])
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Total after debts")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), "The link under the total")
        link.tap()
        sleep(1)
        let chart = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Total after debts over the past days")).firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 5), "The chart's spoken name")
        doesNotShow("Net worth")
    }

    /// More › Privacy & Security says "Hide amounts", never "Privacy Mode"
    @MainActor
    func testHideAmountsSettings() {
        launch(["-demoData", "-plus", "-tab", "more"])
        let privacy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Privacy & Security")).firstMatch
        for _ in 0..<6 where !(privacy.exists && privacy.isHittable) { app.swipeUp() }
        XCTAssertTrue(privacy.label.contains("Hide amounts and Face ID"), "The More row: \(privacy.label)")
        privacy.tap()
        let row = app.buttons["hideAmountsRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The Hide amounts row")
        doesNotShow("Privacy Mode")
        row.tap()
        shows("Keep amounts hidden", "The remember switch")
        shows("It doesn't stop screenshots", "What hiding doesn't do")
        doesNotShow("Privacy Mode")
    }
}
