//
//  StoreShots.swift
//  Nokael Money
//
//  App Store and website guide screenshots, written to SHOTS_DIR. Demo data only
//  (made-up USD amounts). Skipped unless SHOTS_DIR is set
//  (TEST_RUNNER_SHOTS_DIR=/path on the xcodebuild command line).
//

import XCTest

final class StoreShots: XCTestCase {
    private var app: XCUIApplication!
    private var dir = ""

    override func setUpWithError() throws {
        dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? ""
        try XCTSkipIf(dir.isEmpty, "Only when taking the screenshots")
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func open(_ extra: [String]) {
        app.terminate()
        app.launchArguments = ["-demoData", "-demoCurrency", "USD", "-plus", "-screenshots",
                               "-AppleLocale", "en_US", "-AppleLanguages", "(en)"] + extra
        app.launch()
        sleep(3)
    }

    private func shot(_ name: String) {
        sleep(1)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testStoreAndGuide() {
        open([]); shot("home")
        open(["-tab", "accounts"]); shot("accounts")
        // Friends are further down Accounts
        let people = app.staticTexts["PEOPLE"].exists ? app.staticTexts["PEOPLE"] : app.staticTexts["People"]
        for _ in 0..<4 where !(people.exists && people.isHittable && people.frame.minY < 700) { app.swipeUp() }
        shot("people")
        open(["-tab", "budget"]); shot("budget")
        open(["-tab", "bills"]); shot("bills")
        open(["-screen", "forecast"]); shot("forecast")
        open(["-screen", "reports"]); shot("reports")
        open(["-screen", "ask"]); shot("ask")
        open(["-screen", "capture"]); shot("capture")
        open(["-screen", "choose"]); shot("choose")
        open(["-screen", "import"]); shot("import")
        open(["-screen", "paywall"]); shot("plus")
    }

    /// The + menu on Home, for the guide
    func testPlusMenu() {
        open([])
        let plus = app.buttons["Add an item"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap()
        shot("plusmenu")
    }

    /// A bill and a purchase notification, opened to show their buttons. The shell sends them
    /// with `simctl push` (made-up content) once notifications are allowed; see the run notes.
    func testNotifications() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        addUIInterruptionMonitor(withDescription: "Allow") { alert in
            let allow = alert.buttons["Allow"]
            if allow.exists { allow.tap(); return true }
            return false
        }
        open(["-screen", "settings"])
        let notifications = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notifications")).firstMatch
        for _ in 0..<6 where !(notifications.exists && notifications.isHittable) { app.swipeUp() }
        if notifications.exists { notifications.tap() }
        let banners = app.buttons["Show banners and sounds"]
        if banners.waitForExistence(timeout: 5) { banners.tap() }
        sleep(2)
        if springboard.alerts.buttons["Allow"].exists { springboard.alerts.buttons["Allow"].tap() }
        app.tap()
        try? "ready".write(toFile: dir + "/notify-ready", atomically: true, encoding: .utf8)
        XCUIDevice.shared.press(.home)
        for (name, text) in [("notify-bill", "Rent is due"), ("notify-purchase", "Blue Bottle")] {
            let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(banner.waitForExistence(timeout: 120), "No \(name) banner")
            banner.press(forDuration: 1.2)
            sleep(2)
            shot(name)
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            sleep(2)
        }
    }

    /// Main screens only, for checking small phones and the largest text size
    func testLayoutCheck() {
        let size = ProcessInfo.processInfo.environment["TEXT_SIZE"].map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
        for (name, extra) in [("home", [String]()), ("accounts", ["-tab", "accounts"]), ("budget", ["-tab", "budget"]),
                              ("bills", ["-tab", "bills"]), ("reports", ["-screen", "reports"]), ("add", ["-screen", "add"])] {
            open(extra + size); shot("check-\(name)")
            if name == "bills" {
                let rent = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Rent")).firstMatch
                for _ in 0..<6 where !(rent.exists && rent.isHittable) { app.swipeUp() }
                if rent.exists { rent.tap(); sleep(1); shot("check-bill-page"); app.swipeUp(); shot("check-bill-page-2") }
            }
        }
    }
}
