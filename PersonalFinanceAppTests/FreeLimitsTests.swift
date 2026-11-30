//
//  FreeLimitsTests.swift
//  Nokael Money
//
//  The free app keeps the first 3 accounts and 5 bills open. Anything past that
//  stays counted but locked. People and loans don't count. Names and numbers are made up.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct FreeLimitsTests {
    static func eur(_ v: Decimal) -> Money { Money(v, currency: "EUR") }

    let container: ModelContainer
    let store: LedgerStore
    let today = LedgerStoreTests.date(2026, 11, 10)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.updateSettings { $0.currency = "EUR"; $0.localeIdentifier = "de_DE" }
        try store.addStarterCategories()
    }

    private var limits: FreeLimits { FreeLimits(snapshot: store.snapshot) }

    @discardableResult
    private func account(_ name: String, _ kind: AccountKind = .bank) throws -> LedgerAccountRecord {
        try store.createAccount(name: name, kind: kind, opening: Self.eur(100), openingDate: today)
    }

    private func bill(_ name: String) throws -> PlannedItem {
        let item = PlannedItem(name: name, direction: .outflow, amount: Self.eur(20),
                               schedule: Schedule(start: today, frequency: .monthly(every: 1)), accountId: store.snapshot.accounts.first?.id)
        try store.savePlannedItem(item)
        return item
    }

    @Test func theFirstThreeAccountsStayOpenAndTheFourthIsLocked() throws {
        let first = try account("Giro")
        try account("Bargeld", .cash)
        try account("Sparbuch", .savings)
        #expect(!limits.allows(.newAccount))
        let fourth = try account("Kreditkarte", .creditCard)
        #expect(limits.allows(.account(first.id)))
        #expect(!limits.allows(.account(fourth.id)))
        #expect(limits.lockedAccounts == [fourth.id])
    }

    @Test func peopleAndLoansDontCount() throws {
        try account("Giro")
        try account("Anna", .lent)
        try account("Autokredit", .loan)
        #expect(limits.countedAccounts.map(\.name) == ["Giro"])
        #expect(limits.allows(.newAccount))
    }

    @Test func aLockedAccountStillCountsInTheBalances() throws {
        for name in ["A", "B", "C", "D"] { try account(name) }
        let total = store.snapshot.accounts.map { store.snapshot.balance($0.id) }.sum("EUR")
        #expect(total == Self.eur(400))
    }

    @Test func theSixthBillIsLocked() throws {
        try account("Giro")
        var items: [PlannedItem] = []
        for name in ["Miete", "Strom", "Handy", "Internet", "Gym"] { items.append(try bill(name)) }
        #expect(!limits.allows(.newBill))
        let sixth = try bill("Streaming")
        #expect(limits.allows(.bill(items[0].id)))
        #expect(!limits.allows(.bill(sixth.id)))
    }

    @Test func exportAlwaysNeedsPlus() {
        #expect(!limits.allows(.export))
        #expect(FreeLimits.feature(for: .export) == .exportBackup)
        #expect(FreeLimits.feature(for: .newAccount) == .moreAccounts)
        #expect(FreeLimits.feature(for: .newBill) == .moreBills)
    }
}
