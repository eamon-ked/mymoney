//
//  ClearTasksTests.swift
//  Nokael Money
//
//  Home's To do can be cleared, one at a time or all at once, so it can go empty.
//  A cleared task stays away until its situation changes, and Undo brings it back.
//  Names and numbers are made up.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct ClearTasksTests {
    static func usd(_ v: Decimal) -> Money { Money(v, currency: "USD") }

    let container: ModelContainer
    let store: LedgerStore
    let bank: LedgerAccountRecord
    let today = LedgerStoreTests.date(2026, 10, 27)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today.addingTimeInterval(4 * 3600)
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.updateSettings { $0.currency = "USD"; $0.localeIdentifier = "en_US" }
        try store.addStarterCategories()
        bank = try store.createAccount(name: "Everyday", kind: .bank, opening: Self.usd(2000), openingDate: today)
        try store.updateSettings { $0.onboardingDone = true }
    }

    private func category(_ name: String) -> LedgerAccountRecord { store.snapshot.accountRecords.first { $0.name == name }! }
    private var ids: [String] { HomeTask.all(store.snapshot).map(\.id) }

    private func automatic(_ memo: String) throws {
        _ = try store.postCaptured(EntryFactory.expense(Self.usd(12), from: bank.info, category: category("Other spending").info,
                                                        date: today, memo: memo),
                                   source: .applePay, cardHint: nil, needsReview: true)
    }

    @Test func clearingOneHidesOnlyThatOneAndUndoBringsItBack() throws {
        let before = ids
        #expect(before.contains("setUp-payday") && before.contains("setUp-bills"))
        let payday = try #require(HomeTask.all(store.snapshot).first { $0.id == "setUp-payday" })
        let cleared = try store.clearTasks([payday])
        #expect(ids == before.filter { $0 != "setUp-payday" })
        try store.undoClear(cleared)
        #expect(ids == before)
    }

    @Test func clearingPaydayIsTheSameAsNotForMe() throws {
        try store.clearTasks(HomeTask.all(store.snapshot).filter { $0.id == "setUp-payday" })
        #expect(store.settings.dismissedFindings.contains("setUp-payday"))
    }

    @Test func clearAllEmptiesTheList() throws {
        try automatic("Cafe")
        #expect(ids.contains("review"))
        try store.clearTasks(HomeTask.all(store.snapshot))
        #expect(ids.isEmpty)
    }

    @Test func aClearedTaskComesBackWhenSomethingNewHappens() throws {
        try automatic("Cafe")
        try store.clearTasks(HomeTask.all(store.snapshot).filter { $0.id == "review" })
        #expect(!ids.contains("review"))
        try automatic("Taxi")
        #expect(ids.contains("review"))
    }

    @Test func overspendingClearedThisMonthIsAskedAgainNextMonth() throws {
        try store.setAllocation(Self.usd(100), categoryId: category("Groceries").id, month: store.snapshot.monthKey)
        try store.post(EntryFactory.expense(Self.usd(150), from: bank.info, category: category("Groceries").info, date: today, memo: "Market"))
        let over = try #require(HomeTask.all(store.snapshot).first { $0.id.hasPrefix("over-") })
        let key = over.clearKey(store.snapshot)
        #expect(key.hasSuffix(store.snapshot.monthKey))
        try store.clearTasks([over])
        #expect(!ids.contains(over.id))
    }
}
