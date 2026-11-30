//
//  HomeBillsTests.swift
//  Nokael Money
//
//  Home lists only bills due within a week; the Bills tab keeps the next 30 days.
//  Made-up data only.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct HomeBillsTests {
    let container: ModelContainer
    let store: LedgerStore
    let today = LedgerStoreTests.date(2026, 11, 22)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today.addingTimeInterval(4 * 3600)
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.updateSettings { $0.currency = "USD"; $0.localeIdentifier = "en_US"; $0.onboardingDone = true }
        try store.addStarterCategories()
    }

    private func bill(_ name: String, inDays days: Int, account: UUID) throws {
        let start = LedgerStoreTests.dubai.date(byAdding: .day, value: days, to: today)!
        try store.savePlannedItem(PlannedItem(name: name, direction: .outflow, amount: Money(Decimal(50), currency: "USD"),
                                              schedule: Schedule(start: start, frequency: .monthly(every: 1)),
                                              accountId: account))
    }

    @Test("Home shows bills due within 7 days, the Bills tab the next 30")
    func onlyThisWeek() throws {
        let bank = try store.createAccount(name: "Everyday", kind: .bank, opening: Money(Decimal(2000), currency: "USD"), openingDate: today)
        try bill("Phone", inDays: 3, account: bank.id)
        try bill("Gym", inDays: 7, account: bank.id)
        try bill("Insurance", inDays: 8, account: bank.id)
        try bill("Rent", inDays: 20, account: bank.id)
        let app = Redesign.AppModel(store: store, plus: PlusStore())
        #expect(Set(app.billsDueThisWeek.map(\.name)) == ["Phone", "Gym"])
        #expect(Set(app.unpaidBills.map(\.name)) == ["Phone", "Gym", "Insurance", "Rent"])
    }

    @Test("Nothing due this week leaves Home's list empty")
    func noneThisWeek() throws {
        let bank = try store.createAccount(name: "Everyday", kind: .bank, opening: Money(Decimal(2000), currency: "USD"), openingDate: today)
        try bill("Rent", inDays: 12, account: bank.id)
        let app = Redesign.AppModel(store: store, plus: PlusStore())
        #expect(app.billsDueThisWeek.isEmpty)
        #expect(app.unpaidBills.count == 1)
    }
}
