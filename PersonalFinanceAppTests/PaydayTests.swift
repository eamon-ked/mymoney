//
//  PaydayTests.swift
//  Nokael Money
//
//  "I received my salary" uses the salary saved in Plan and does the month's routine.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct PaydayTests {
    static func aed(_ v: Decimal) -> Money { Money(v, currency: "AED") }

    let container: ModelContainer
    let store: LedgerStore
    let bank: LedgerAccountRecord
    let savings: LedgerAccountRecord
    let today = LedgerStoreTests.date(2026, 10, 25)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let now = today
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { now })
        try store.addStarterCategories()
        _ = try store.createAccount(name: "Cash", kind: .cash, opening: Self.aed(100), openingDate: today)
        bank = try store.createAccount(name: "ENBD Current", kind: .bank, opening: Self.aed(1000), openingDate: today)
        savings = try store.createAccount(name: "Wio Savings", kind: .savings, opening: Self.aed(0), openingDate: today)
        try store.updateSettings { $0.onboardingDone = true; $0.lastUsedAccountId = nil }
    }

    private func category(_ name: String) -> LedgerAccountRecord {
        store.snapshot.accountRecords.first { $0.name == name }!
    }

    private func addSalary() throws {
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.aed(20000),
                                              schedule: Schedule(start: today, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
    }

    @Test func usesTheSalaryInPlanNotTheFirstAccountOrCategory() throws {
        try addSalary()
        let plan = PaydayPlan.make(store.snapshot)
        #expect(plan.amount == Self.aed(20000))
        #expect(plan.accountId == bank.id)
        #expect(plan.occurrence != nil)

        _ = try plan.run(store, choices: .init(copyBudget: false), date: today, key: UUID())
        #expect(store.snapshot.balance(bank.id) == Self.aed(21000))
        let entry = try #require(store.snapshot.entries().first { $0.kind == .income })
        #expect(entry.lines.contains { $0.accountId == category("Salary").id })
        #expect(entry.occurrenceId == plan.occurrence?.id)
        // Asking again the same month knows it's done
        #expect(PaydayPlan.make(store.snapshot).alreadyReceived != nil)
    }

    @Test func salaryFromAStatementSettlesTheExpectedPayday() throws {
        let tomorrow = LedgerStoreTests.date(2026, 10, 26)
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.aed(20000),
                                              schedule: Schedule(start: tomorrow, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
        let row = LedgerStore.ImportedRow(date: today, memo: "SALARY", amount: Self.aed(20000),
                                          target: .category(category("Salary").id), key: UUID())
        _ = try store.importRows([row], into: bank.id)

        #expect(PaydayPlan.dueSalary(store.snapshot) == nil)
        #expect(PaydayPlan.make(store.snapshot).alreadyReceived != nil)
        let entry = try #require(store.snapshot.entries().first { $0.kind == .income })
        #expect(entry.occurrenceId != nil)
    }

    @Test func rentDueOnPaydayIsHeldBack() throws {
        let payday = LedgerStoreTests.date(2026, 10, 27)
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.aed(20000),
                                              schedule: Schedule(start: payday, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
        try store.savePlannedItem(PlannedItem(name: "Rent", direction: .outflow, amount: Self.aed(800),
                                              schedule: Schedule(start: payday, frequency: .monthly(every: 1)),
                                              accountId: bank.id))
        let sts = store.snapshot.safeToSpend()
        // Runs to the day before payday, but rent on payday still comes out
        #expect(sts.periodEnd < payday)
        #expect(sts.obligations.contains { $0.label == "Rent" && $0.detail == "Due on payday" })
        #expect(sts.amount == Self.aed(1100 - 800) - store.snapshot.settings.buffer)

        // The breakdown on its automatic period, with the buffer being edited, tells the same story
        let preview = store.snapshot.safeToSpend(buffer: store.snapshot.settings.buffer)
        #expect(preview.amount == sts.amount)
        #expect(preview.obligationsTotal == sts.obligationsTotal)
    }

    @Test func payThatComesFirstLetsPaydayBillsWait() throws {
        let payday = LedgerStoreTests.date(2026, 10, 27)
        try store.savePlannedItem(PlannedItem(name: "Salary", direction: .inflow, amount: Self.aed(20000),
                                              schedule: Schedule(start: payday, frequency: .monthly(every: 1)),
                                              accountId: bank.id, categoryId: category("Salary").id))
        try store.savePlannedItem(PlannedItem(name: "Rent", direction: .outflow, amount: Self.aed(1500),
                                              schedule: Schedule(start: payday, frequency: .monthly(every: 1)),
                                              accountId: bank.id))
        // Careful by default: rent goes out before pay, so the day dips below zero
        #expect(store.snapshot.cashForecast(days: 5).days.first { $0.low.isNegative } != nil)

        try store.updateSettings { $0.payBeforeBills = true }
        let sts = store.snapshot.safeToSpend()
        #expect(!sts.obligations.contains { $0.label == "Rent" })
        #expect(sts.amount == Self.aed(1100) - store.snapshot.settings.buffer)
        let forecast = store.snapshot.cashForecast(days: 5)
        #expect(forecast.days.allSatisfy { !$0.low.isNegative })
        #expect(forecast.firstShortfall == nil)

        // Kept in backups
        let dto = SettingsDTO(store.settings)
        #expect(dto.payBeforeBills == true)
    }

    @Test func movingRentsDueDateMovesTheUnpaidOnes() throws {
        var rent = PlannedItem(name: "Rent", direction: .outflow, amount: Self.aed(800),
                               schedule: Schedule(start: today, frequency: .monthly(every: 1)), accountId: bank.id)
        try store.savePlannedItem(rent)
        rent.schedule.start = LedgerStoreTests.date(2026, 11, 1)
        try store.savePlannedItem(rent)
        let due = store.snapshot.occurrences.filter { $0.itemId == rent.id }.map(\.dueDate)
        let days = Set(due.map { store.calendar.component(.day, from: $0) })
        #expect(days == [1])
        #expect(due.min().map { store.calendar.isDate($0, inSameDayAs: LedgerStoreTests.date(2026, 11, 1)) } == true)
    }

    @Test func savingIntoAGoalLowersBudgetAndSafeToSpendAlike() throws {
        let goal = Reserve(name: "Emergency fund", amount: Self.aed(0), accountId: bank.id, target: Self.aed(5000))
        try store.saveReserve(goal)
        let month = store.snapshot.monthKey
        let budgetBefore = store.snapshot.budget.availableToAllocate(month: month)
        let stsBefore = try #require(store.snapshot.safeToSpend().amount)
        try store.addToGoal(goal.id, amount: Self.aed(300), from: nil, date: today, key: UUID())
        #expect(store.snapshot.budget.availableToAllocate(month: month) == budgetBefore - Self.aed(300))
        #expect(store.snapshot.safeToSpend().amount == stsBefore - Self.aed(300))
    }

    @Test func aDifferentAmountSaidThisMonthWins() throws {
        try addSalary()
        let plan = PaydayPlan.make(store.snapshot, said: Self.aed(21500))
        _ = try plan.run(store, choices: .init(copyBudget: false), date: today, key: UUID())
        #expect(store.snapshot.balance(bank.id) == Self.aed(22500))
    }

    @Test func doesTheMonthsBudgetAndGoals() throws {
        try addSalary()
        let previous = BudgetMonth.adding(-1, to: store.snapshot.monthKey, calendar: store.calendar)
        try store.setAllocation(Self.aed(1500), categoryId: category("Groceries").id, month: previous)
        try store.setAllocation(Self.aed(400), categoryId: category("Transport").id, month: previous)
        let target = store.calendar.date(byAdding: .month, value: 9, to: today)!
        try store.saveReserve(Reserve(name: "Holiday", amount: Self.aed(0), accountId: savings.id,
                                      target: Self.aed(5000), targetDate: target))

        let plan = PaydayPlan.make(store.snapshot)
        #expect(plan.budgetCount == 2 && plan.budgetTotal == Self.aed(1900))
        let goal = try #require(plan.goals.first)
        #expect(goal.amount == Self.aed(500))

        let done = try plan.run(store, choices: .init(copyBudget: true, goals: [goal.id]), date: today, key: UUID())
        #expect(done.count == 3)
        let month = store.snapshot.monthKey
        #expect(store.snapshot.budget.allocated(category("Groceries").id, month: month) == Self.aed(1500))
        #expect(store.snapshot.goals.first?.amount == Self.aed(500))
        #expect(store.snapshot.balance(savings.id) == Self.aed(500))
    }

    @Test func withNoSalaryInPlanItRemembersIt() throws {
        let plan = PaydayPlan.make(store.snapshot, said: Self.aed(18000))
        #expect(plan.item == nil)
        _ = try plan.run(store, choices: .init(copyBudget: false, remember: true), date: today, key: UUID())
        let saved = try #require(PaydayPlan.salaryItem(store.snapshot))
        #expect(saved.amount == Self.aed(18000))
    }

    @Test func askCanSeeTheSalary() throws {
        try addSalary()
        let overview = FinanceDigest(store.snapshot).overview
        let line = overview.split(separator: "\n").first { $0.hasPrefix("- Salary:") }.map(String.init) ?? ""
        #expect(line.contains("20,000") && line.contains("paid into ENBD Current"), "\(overview)")
        #expect(overview.contains("next expected"))
    }

    @Test func recognisesSalaryWording() {
        #expect(PaydayPlan.mentionsSalary("I received my salary today"))
        #expect(PaydayPlan.mentionsSalary("got paid"))
        #expect(!PaydayPlan.mentionsSalary("received 200 from Sam"))
    }
}
