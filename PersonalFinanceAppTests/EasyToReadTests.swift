//
//  EasyToReadTests.swift
//  Nokael Money
//
//  Amounts that are easy to read, what Listen reads out, the how-to videos in
//  Help, and the plain words when there isn't enough money. Made-up data only.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct EasyToReadTests {
    let container: ModelContainer
    let store: LedgerStore
    let today = LedgerStoreTests.date(2026, 11, 22)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today.addingTimeInterval(4 * 3600)
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
    }

    private func model(_ currency: String, _ locale: String) throws -> Redesign.AppModel {
        try store.updateSettings { $0.currency = currency; $0.localeIdentifier = locale }
        let app = Redesign.AppModel(store: store, plus: PlusStore())
        // Privacy Mode is remembered between launches: start every check with it off
        app.privacy.on = false
        return app
    }

    /// The sign and the number are joined by a space that never breaks a line; compare it as a plain space
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{00A0}", with: " ") }

    @Test("Whole amounts drop .00 and use the local sign; pennies stay when there are some")
    func amounts() throws {
        let usd = try model("USD", "en_US")
        #expect(usd.money(Decimal(3250)) == "$3,250")
        #expect(usd.money(Decimal(string: "45.5")!) == "$45.50")
        #expect(usd.money(Decimal(string: "-419.5")!) == "-$419.50")
        #expect(usd.money(Decimal(0)) == "$0")

        let aed = try model("AED", "en_AE")
        #expect(plain(aed.money(Decimal(12000))) == "AED 12,000")
        #expect(try model("GBP", "en_GB").money(Decimal(20)) == "£20")
        #expect(try model("INR", "en_IN").money(Decimal(string: "99.99")!) == "₹99.99")
        // Three decimal places where the currency has them
        #expect(plain(try model("KWD", "en_KW").money(Decimal(string: "1.25")!)) == "KWD 1.250")
    }

    @Test("Privacy Mode still hides every amount")
    func privacy() throws {
        let app = try model("USD", "en_US")
        app.privacy.on = true
        defer { app.privacy.on = false }
        #expect(!app.money(Decimal(3250)).contains("3"))
        #expect(app.money(Decimal(3250), revealed: true) == "$3,250")
    }

    @Test("Listen reads the title, then each step by number, then the tip")
    func spoken() {
        let text = Redesign.spoken(title: "Add a bill", steps: ["Open Bills.", "Tap Add bill."], tip: "It repeats.")
        #expect(text == "Add a bill.\nStep 1. Open Bills.\nStep 2. Tap Add bill.\nTip. It repeats.")
    }

    @Test("Every how-to video is in the app, and each one belongs to a Help topic")
    func videos() {
        let ids = Set(AppGuide.topics.map(\.id))
        for (topic, _) in Redesign.GuideVideo.files {
            #expect(ids.contains(topic), "No Help topic \(topic)")
            #expect(Redesign.GuideVideo.url(for: topic) != nil, "No video for \(topic)")
        }
        #expect(Redesign.GuideVideo.url(for: "backup") == nil)
    }

    @Test("Short of money says how much more is needed, and by when")
    func shortBy() throws {
        let app = try model("USD", "en_US")
        app.safePeriod = .week
        #expect(app.shortByLabel == "in the next 7 days")
        app.safePeriod = .untilPayday
        // No payday yet: a date, never "payday"
        #expect(app.shortByLabel.hasPrefix("by "))
    }
    @Test("A picked date must be after today: one that ends today would leave out the bills due soon")
    func aPickedDateIsAfterToday() throws {
        let app = try model("USD", "en_US")
        let s = app.snapshot
        // Ending today counts as no choice, so the usual period is used
        #expect(SafePeriod.date.end(in: s, picked: s.today) == nil)
        let tomorrow = try #require(s.calendar.date(byAdding: .day, value: 1, to: s.today))
        #expect(SafePeriod.date.end(in: s, picked: tomorrow) == s.endOfDay(tomorrow))
        // Choosing "A date" starts after today
        #expect(SafePeriod.defaultDate(in: s) > s.endOfDay(s.today))
    }

    @Test("A statement that can't be read says why in plain words, and Help finds what to do")
    func statementTrouble() throws {
        try store.updateSettings { $0.currency = "AED"; $0.localeIdentifier = "en_AE" }
        let bank = try store.addAccount(name: "Everyday", kind: .bank, balance: Money(0, currency: "AED"), openingDate: today)
        let review = StatementReview(accountId: bank.id, store: store)
        review.load("Shopping list\nMilk\nBread\n", named: "list.csv")
        let said = try #require(review.error)
        #expect(!said.contains("Couldn't") && said.split(separator: " ").count <= 25)

        // A row with no date at all says so, without empty quote marks
        #expect(ImportError.unreadableDate(row: 1, text: "").errorDescription == "Row 1 has no date, so the app can't read the list of payments.")
        #expect(AppGuide.match("my statement is not working").first?.id == "importTrouble")
        #expect(AppGuide.match("my bank statement PDF won't open").first?.id == "importTrouble")
        #expect(AppGuide.match("import a bank statement").first?.id == "import")
        #expect(AppGuide.match("apple pay automation isn't working").first?.id == "automationOff")
    }
    @Test("A problem report says where reading stopped, and never what's in the statement")
    func reportHasNoPersonalData() throws {
        try store.updateSettings { $0.currency = "AED"; $0.localeIdentifier = "en_AE" }
        let bank = try store.addAccount(name: "Jane's Everyday", kind: .bank, balance: Money(0, currency: "AED"), openingDate: today)
        let review = StatementReview(accountId: bank.id, store: store)
        let csv = """
        Date,Description,Amount,Balance
        01/07/2026,Salary from Okafor Trading ref 77889900,"5,432.10","9,876.54"
        02/07/2026,Card 4439-1XXX-XXXX-0471 Lulu Hypermarket,-123.45,"9,753.09"
        someday,Transfer to Jane Okafor IBAN AE070331234567890123456,-250.00,"9,503.09"
        """
        review.load(csv, named: "jane-okafor-statement-7401.csv")
        #expect(review.failure == "unreadableDate" && review.failedRow == 3)

        let report = ImportReport.body(review).joined(separator: "\n")
        for secret in ["Jane", "Okafor", "Lulu", "77889900", "4439", "0471", "AE07", "5,432", "5432", "123", "9,876", "250", "someday",
                       "7401", "Salary", "Transfer", "Hypermarket"] {
            #expect(!report.contains(secret), "The report shows \(secret)")
        }
        #expect(report.contains("Problem: unreadableDate at row 3"))
        #expect(report.contains("Columns: Date · Description · Amount · Balance"))
        #expect(report.contains("99/99/9999 | words×"))
        #expect(report.contains("3: words×1 | words×"))

        // Column names the app doesn't know are counted, never shown
        #expect(ImportReport.columnName("Henry Kamoga") == "unknown (2 words)")
        #expect(ImportReport.columnName("التفاصيل Details") == "details +1 unknown" || ImportReport.columnName("التفاصيل Details") == "التفاصيل details")
        #expect(ImportReport.shape("1,234.50Cr") == "9,9.9Aa")
        #expect(ImportReport.shape("01JUL26") == "99AAA99")
        #expect(ImportReport.mailURL(report)?.absoluteString.hasPrefix("mailto:money@nokael.com?subject=") == true)
    }
}
