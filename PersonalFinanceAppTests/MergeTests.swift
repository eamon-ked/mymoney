//
//  MergeTests.swift
//  Nokael Money
//
//  One payment saved twice (a bank message, then the payday reminder or a typed entry) is joined into one
//  instead of deleted: counted once, with the best of both kept, and Undo puts both back. The payday
//  reminder doesn't add pay a bank message already saved. Names and numbers are made up.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct MergeTests {
    static func usd(_ v: Decimal) -> Money { Money(v, currency: "USD") }

    let container: ModelContainer
    let store: LedgerStore
    let bank: LedgerAccountRecord
    let other: LedgerAccountRecord
    let today = LedgerStoreTests.date(2026, 10, 25)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.updateSettings { $0.currency = "USD"; $0.localeIdentifier = "en_US" }
        try store.addStarterCategories()
        bank = try store.createAccount(name: "Everyday", kind: .bank, opening: Self.usd(1000), openingDate: today.addingTimeInterval(-86400 * 40))
        other = try store.createAccount(name: "Spare", kind: .bank, opening: Self.usd(0), openingDate: today.addingTimeInterval(-86400 * 40))
        try store.updateSettings { $0.onboardingDone = true }
    }

    private func category(_ name: String) -> LedgerAccountRecord { store.snapshot.accountRecords.first { $0.name == name }! }
    private var balance: Money { store.snapshot.balance(bank.id) }

    /// Pay a bank message saved without a name, so it went to "Other income"
    private func fromMessage(_ amount: Decimal = 3000, hoursAgo: Double = 9) throws -> UUID {
        let entry = try EntryFactory.income(Self.usd(amount), to: bank.info, category: category("Other income").info,
                                            date: today.addingTimeInterval(-3600 * hoursAgo), memo: "Other income")
        return try store.postCaptured(entry, source: .sms, cardHint: nil, needsReview: false)
    }

    private func typed(_ amount: Decimal = 3000, memo: String = "Salary", category name: String = "Salary", into account: LedgerAccountRecord? = nil) throws -> UUID {
        try store.post(EntryFactory.income(Self.usd(amount), to: (account ?? bank).info, category: category(name).info, date: today, memo: memo),
                       notes: "From the payday reminder")
    }

    // MARK: - Joining

    @Test func theTypedOneJoinsTheBankOneAndItsDetailsCarryOver() throws {
        let message = try fromMessage(), mine = try typed()
        #expect(balance == Self.usd(7000))

        let merged = try store.merge(mine, into: message)
        #expect(balance == Self.usd(4000))
        #expect(merged.dropped == mine)
        #expect(merged.keptBefore == message)
        let kept = try #require(store.entryRecord(merged.kept))
        #expect(kept.source == .sms)
        #expect(kept.memo == "Salary")
        #expect(kept.lines.contains { $0.accountId == category("Salary").id })
        #expect(kept.notes == "From the payday reminder")
        #expect(store.entryRecord(mine)?.status == .void)
        #expect(store.auditTrail.contains { $0.action == "entry.merged" && $0.subjectId == merged.kept })
    }

    @Test func whicheverIsOpenTheBankOneStays() throws {
        let message = try fromMessage(), mine = try typed()
        let merged = try store.merge(message, into: mine)
        #expect(merged.dropped == mine)
        #expect(store.entryRecord(merged.kept)?.source == .sms)
        #expect(balance == Self.usd(4000))
    }

    @Test func undoPutsBothBackExactly() throws {
        let message = try fromMessage(), mine = try typed()
        let merged = try store.merge(mine, into: message)
        try store.undoMerge(merged)
        #expect(balance == Self.usd(7000))
        #expect(store.entryRecord(message)?.status == .posted)
        #expect(store.entryRecord(mine)?.status == .posted)
        #expect(store.entryRecord(merged.kept)?.status == .void)
        #expect(store.entryRecord(message)?.memo == "Other income")
        #expect(throws: StoreError.self) { try store.undoMerge(merged) }
    }

    @Test func theBillItPaidMovesToTheKeptOne() throws {
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.usd(3000),
                                              schedule: Schedule(start: today, frequency: .monthly(every: 1)),
                                              accountId: other.id, categoryId: category("Salary").id))
        let occ = try #require(store.snapshot.occurrences.first)
        let message = try fromMessage()
        let paid = try store.pay(occurrenceId: occ.id, amount: Self.usd(3000), accountId: bank.id, categoryId: nil, date: today, key: UUID())

        let merged = try store.merge(paid, into: message)
        #expect(store.entryRecord(merged.kept)?.occurrenceId == occ.id)
        #expect(store.snapshot.occurrences.first { $0.id == occ.id }?.remaining.isZero == true)
        try store.undoMerge(merged)
        #expect(store.entryRecord(paid)?.occurrenceId == occ.id)
        #expect(store.snapshot.occurrences.first { $0.id == occ.id }?.remaining.isZero == true)
        #expect(balance == Self.usd(7000))
    }

    @Test func nothingToCarryLeavesTheKeptOneAsItIs() throws {
        let a = try typed(memo: "Gift", category: "Other income"), b = try typed(memo: "Gift", category: "Other income")
        let merged = try store.merge(a, into: b)
        #expect(merged.kept == b && merged.keptBefore == nil)
        #expect(balance == Self.usd(4000))
    }

    @Test func differentKindsArentJoined() throws {
        let income = try typed()
        let spent = try store.post(EntryFactory.expense(Self.usd(3000), from: bank.info, category: category("Other spending").info, date: today, memo: "Rent"))
        #expect(throws: StoreError.self) { try store.merge(income, into: spent) }
        #expect(store.entryRecord(income)?.status == .posted)
        #expect(store.entryRecord(spent)?.status == .posted)
    }

    // MARK: - What's offered

    @Test func theSameAmountNearbyIsOfferedSameAccountFirst() throws {
        let message = try fromMessage()
        let elsewhere = try typed(into: other)
        _ = try typed(2999)
        let mine = try typed()
        let offered = store.mergeCandidates(for: try #require(store.entryRecord(mine))).map(\.id)
        #expect(offered == [message, elsewhere])
    }

    @Test func farApartIsntOffered() throws {
        _ = try fromMessage(hoursAgo: 24 * 6)
        let mine = try typed()
        #expect(store.mergeCandidates(for: try #require(store.entryRecord(mine))).isEmpty)
    }

    // MARK: - Not saved twice in the first place

    @Test func paydayFindsPayABankMessageAlreadySaved() throws {
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.usd(3000),
                                              schedule: Schedule(start: today, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
        _ = try fromMessage()
        let plan = PaydayPlan.make(store.snapshot)
        let done = try plan.run(store, choices: .init(copyBudget: false), date: today, key: UUID())
        #expect(balance == Self.usd(4000))
        #expect(done.first?.contains("already") == true)
        #expect(PaydayPlan.make(store.snapshot).alreadyReceived != nil)
    }

    @Test func exactPayIntoThePayAccountSettlesTheExpectedSalary() throws {
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.usd(3000),
                                              schedule: Schedule(start: today, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
        _ = try fromMessage()
        try store.linkExpectedIncome()
        #expect(PaydayPlan.dueSalary(store.snapshot) == nil)
    }
}
