import Foundation
import Testing
@testable import NokaelCore

struct RecapTests {
    private func eur(_ v: Int64) -> Money { Money(minorUnits: v * 100, currency: "EUR") }

    private func line(_ name: String, _ amount: Int64, planned: Int64? = nil) -> CategoryTotal {
        CategoryTotal(categoryId: UUID(), name: name, amount: eur(amount), previous: eur(0), planned: planned.map(eur))
    }

    private func report(income: Int64, spending: Int64, before: Int64 = 0, lines: [CategoryTotal] = []) -> MonthReport {
        MonthReport(totals: MonthTotals(month: "2026-10", income: eur(income), spending: eur(spending)),
                    previous: MonthTotals(month: "2026-09", income: eur(0), spending: eur(before)),
                    spending: lines, income: [])
    }

    @Test func keptPartOfIncomeLeadsTheCard() throws {
        let recap = try #require(MonthRecap.from(report(income: 4000, spending: 3080)))
        #expect(recap.headline == .kept(percent: 23))
    }

    @Test func spendingLessThanLastMonthWhenNothingWasKept() throws {
        let recap = try #require(MonthRecap.from(report(income: 2000, spending: 2200, before: 2500)))
        #expect(recap.headline == .spentLess(percent: 12))
    }

    @Test func aSmallDropIsNotCelebrated() throws {
        let recap = try #require(MonthRecap.from(report(income: 0, spending: 980, before: 1000)))
        #expect(recap.headline == .atAGlance)
    }

    @Test func onBudgetCountsOnlyPlannedCategories() throws {
        let lines = [line("Rent", 1500, planned: 1500), line("Food", 400, planned: 450),
                     line("Fun", 300, planned: 200), line("Gifts", 100)]
        let recap = try #require(MonthRecap.from(report(income: 0, spending: 2300, before: 2300, lines: lines)))
        #expect(recap.headline == .onBudget(categories: 2, of: 3))
    }

    @Test func overspentMonthWithoutWinsIsAtAGlance() throws {
        let lines = [line("Rent", 1500, planned: 1000), line("Food", 600, planned: 400)]
        let recap = try #require(MonthRecap.from(report(income: 1500, spending: 2100, before: 1800, lines: lines)))
        #expect(recap.headline == .atAGlance)
    }

    @Test func sharesArePercentagesOfTheTopThree() throws {
        let lines = [line("Rent", 600), line("Food", 250), line("Transport", 100), line("Fun", 50)]
        let recap = try #require(MonthRecap.from(report(income: 0, spending: 1000, lines: lines)))
        #expect(recap.shares == [.init(name: "Rent", percent: 60), .init(name: "Food", percent: 25),
                                 .init(name: "Transport", percent: 10)])
    }

    @Test func noSpendingMeansNoCard() {
        #expect(MonthRecap.from(report(income: 3000, spending: 0)) == nil)
    }
}
