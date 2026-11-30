//
//  StartHereTests.swift
//  Nokael Money
//
//  Home's Start here card for someone new, saying "This is not a loan", what to put
//  into a goal each payday, and the plain words in Help. Made-up data, in USD.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct StartHereTests {
    let container: ModelContainer
    let store: LedgerStore
    let today = LedgerStoreTests.date(2026, 11, 22)

    static func usd(_ v: Decimal) -> Money { Money(v, currency: "USD") }

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today.addingTimeInterval(4 * 3600)
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.updateSettings { $0.currency = "USD"; $0.localeIdentifier = "en_US" }
        try store.addStarterCategories()
    }

    /// As setup leaves it: one account, setup done, the card switched on and the balance checked
    private func setUp() throws -> LedgerAccountRecord {
        let bank = try store.addAccount(name: "Everyday", kind: .bank, balance: Self.usd(1200), openingDate: today)
        try store.updateSettings {
            $0.onboardingDone = true
            $0.dismissedFindings += [FinanceSnapshot.startHereOn, FinanceSnapshot.startHereBalance]
        }
        return bank
    }

    @Test func newPersonSeesTheCardAndNotTheOldSetUpTasks() throws {
        _ = try setUp()
        let plan = try #require(store.snapshot.startPlan)
        #expect(plan.next == .payday)
        #expect(plan.doneCount == 1)
        #expect(!HomeTask.all(store.snapshot).contains { if case .setUp = $0 { true } else { false } })
        // "Not planned yet" waits for the card's Plan your month step
        #expect(!HomeTask.all(store.snapshot).contains { if case .unplanned = $0 { true } else { false } })
    }

    @Test func peopleWhoSetUpBeforeKeepTheOldTasks() throws {
        _ = try store.addAccount(name: "Everyday", kind: .bank, balance: Self.usd(1200), openingDate: today)
        try store.updateSettings { $0.onboardingDone = true }
        #expect(store.snapshot.startPlan == nil)
        #expect(HomeTask.all(store.snapshot).contains { if case .setUp = $0 { true } else { false } })
    }

    @Test func steppingThroughAndHiding() throws {
        let bank = try setUp()
        try store.savePlannedItem(PlannedItem(name: "Rent", direction: .outflow, amount: Self.usd(800),
                                              schedule: Schedule(start: today.addingTimeInterval(86400 * 5), frequency: .monthly(every: 1)),
                                              accountId: bank.id))
        try store.updateSettings { $0.dismissedFindings.append("setUp-payday") }
        #expect(store.snapshot.startPlan?.next == .spending)
        try store.updateSettings { $0.dismissedFindings.append(FinanceSnapshot.startHereHidden) }
        #expect(store.snapshot.startPlan == nil)
    }

    @Test func notALoanTakesAwayAnEmptyLoanFromAStatement() throws {
        let bank = try setUp()
        let finding = StatementFinding(kind: .loan, name: "Loan", amount: Self.usd(300), nextDate: LedgerStoreTests.date(2026, 12, 5))
        try store.saveFindings([finding])
        try store.acceptFindingAsLoan(finding, accountId: bank.id)
        let loan = try #require(store.snapshot.unfinishedLoans.first)
        let before = store.snapshot.balance(bank.id)
        #expect(store.canDropUnfinishedLoan(loan.id))
        try store.dropUnfinishedLoan(loan.id)
        let s = store.snapshot
        #expect(s.unfinishedLoans.isEmpty)
        #expect(s.paymentItem(for: loan.id) == nil)
        #expect(!s.items.contains { $0.debtId == loan.id })
        #expect(s.accounts.first { $0.id == loan.id } == nil || s.accountRecords.first { $0.id == loan.id }?.archived == true)
        #expect(s.balance(bank.id) == before)
    }

    @Test func aLoanWithPaymentsIsNotTakenAway() throws {
        let bank = try setUp()
        let loan = try store.addUnfinishedLoan(name: "Loan …2001", openingDate: today)
        try store.startLoan(loan.id, payments: [(today, Self.usd(250))], paidFrom: bank.id)
        try store.payDebt(loan.id, from: bank.id, amount: Self.usd(250), interest: .zero("USD"), fees: .zero("USD"),
                          date: today, key: UUID())
        #expect(!store.canDropUnfinishedLoan(loan.id))
        #expect(throws: (any Error).self) { try store.dropUnfinishedLoan(loan.id) }
    }

    @Test func goalAmountEachPayday() throws {
        let bank = try setUp()
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.usd(3000),
                                              schedule: Schedule(start: LedgerStoreTests.date(2026, 11, 28), frequency: .monthly(every: 1)),
                                              accountId: bank.id))
        let goal = Reserve(name: "Holiday", amount: Self.usd(200), accountId: bank.id, target: Self.usd(1000),
                           targetDate: LedgerStoreTests.date(2027, 2, 28))
        try store.saveReserve(goal)
        let saved = try #require(store.snapshot.goals.first)
        let plan = try #require(store.snapshot.paydayPlan(for: saved))
        // 28 Nov, 28 Dec, 28 Jan, 28 Feb
        #expect(plan.count == 4)
        #expect(plan.amount == Self.usd(200))
    }

    @Test("Help never uses the old hard words, and never promises money can't be spent")
    func plainWordsEverywhereInHelp() {
        // "set aside" left this list with the approved wording of 2026-11 ("money you've set aside")
        let old = ["commitment", "obligation", "allocate", "give it a job", "buffer", "needs you",
                   "check against a statement", "starting amount", "you can't spend", "spendable", "outstanding"]
        for topic in AppGuide.topics {
            // Search keywords keep the old words on purpose
            let text = ([topic.title] + topic.steps + [topic.tip, topic.actionTitle].compactMap { $0 }).joined(separator: " ").lowercased()
            for word in old { #expect(!text.contains(word), "\(topic.id) uses \"\(word)\"") }
            // "est." on its own, not the end of "best." or "latest."
            #expect(text.range(of: #"\best\."#, options: .regularExpression) == nil, "\(topic.id) uses \"est.\"")
        }
    }

    @Test("Old words still find the right Help topic")
    func oldWordsStillSearchable() {
        let keywords = AppGuide.topics.flatMap(\.keywords)
        for word in ["set aside", "reconcile", "commitments", "buffer", "starting amount"] {
            #expect(keywords.contains(word), "\(word) is still a keyword")
        }
    }

    @Test("New and changed Help topics use plain words and short sentences")
    func plainHelp() {
        let hard = ["commitment", "obligation", "reconcile", "allocate", "give it a job", "buffer", "est.", "liabilit"]
        for topic in AppGuide.topics where ["goal", "wrongBalance"].contains(topic.id) {
            let text = ([topic.title] + topic.steps + [topic.tip].compactMap { $0 }).joined(separator: " ")
            for word in hard { #expect(!text.lowercased().contains(word), "\(topic.id) uses \(word)") }
            for sentence in text.split(whereSeparator: { ".?!".contains($0) }) {
                #expect(sentence.split(separator: " ").count <= 20, "\(topic.id): \(sentence)")
            }
        }
    }
}
