import Foundation
import Testing
@testable import NokaelCore

struct GoalTests {
    let cal = Fixture.dubai
    let aed = Fixture.aed
    let today = Fixture.date(2026, 10, 25)

    @Test func monthlyAmountToReachTheDate() {
        // 6,000 left by the end of March: Oct, Nov, Dec, Jan, Feb, Mar
        let p = GoalCalculator.progress(saved: aed(4000), target: aed(10000), targetDate: Fixture.date(2027, 3, 31),
                                        today: today, calendar: cal)
        #expect(p.remaining == aed(6000))
        #expect(p.fraction == 0.4)
        #expect(p.status == .needsPerMonth(aed(1000), months: 6))
    }

    @Test func monthlyAmountRoundsUpToTheFils() {
        let p = GoalCalculator.progress(saved: aed(0), target: aed(1000), targetDate: Fixture.date(2026, 12, 1),
                                        today: today, calendar: cal)
        #expect(p.status == .needsPerMonth(aed(333.34), months: 3))
    }

    @Test func reachedNoDateAndPastDue() {
        #expect(GoalCalculator.progress(saved: aed(1200), target: aed(1000), targetDate: nil, today: today, calendar: cal).status == .reached)
        #expect(GoalCalculator.progress(saved: aed(1200), target: aed(1000), targetDate: nil, today: today, calendar: cal).fraction == 1)
        #expect(GoalCalculator.progress(saved: aed(100), target: aed(1000), targetDate: nil, today: today, calendar: cal).status == .noDate)
        #expect(GoalCalculator.progress(saved: aed(100), target: aed(1000), targetDate: Fixture.date(2026, 10, 1),
                                        today: today, calendar: cal).status == .pastDue)
        // Due later this month still leaves this month to save
        #expect(GoalCalculator.progress(saved: aed(100), target: aed(1000), targetDate: Fixture.date(2026, 10, 30),
                                        today: today, calendar: cal).status == .needsPerMonth(aed(900), months: 1))
    }
}

/// What to put aside each payday, in a currency other than the fixture's
struct GoalPerPaydayTests {
    let cal = Fixture.dubai
    let today = Fixture.date(2026, 11, 22)
    func usd(_ v: Decimal) -> Money { Money(v, currency: "USD") }

    @Test func monthlyPaySplitsOverThePaydaysLeft() throws {
        // Paid on the 28th: Nov, Dec, Jan, Feb before the end of February
        let paydays = (0..<6).compactMap { cal.date(byAdding: .month, value: $0, to: Fixture.date(2026, 11, 28)) }
        let p = try #require(GoalCalculator.perPayday(remaining: usd(1000), paydays: paydays, today: today,
                                                      until: Fixture.date(2027, 2, 28), calendar: cal))
        #expect(p.count == 4)
        #expect(p.amount == usd(250))
        #expect(p.next == Fixture.date(2026, 11, 28))
    }

    @Test func everyTwoWeeksMeansSmallerAmounts() throws {
        let paydays = (0..<10).compactMap { cal.date(byAdding: .day, value: 14 * $0, to: Fixture.date(2026, 11, 27)) }
        let p = try #require(GoalCalculator.perPayday(remaining: usd(100), paydays: paydays, today: today,
                                                      until: Fixture.date(2027, 1, 31), calendar: cal))
        // 27 Nov, 11 Dec, 25 Dec, 8 Jan, 22 Jan
        #expect(p.count == 5)
        #expect(p.amount == usd(20))
    }

    @Test func noPaydayBeforeTheDateOrNothingLeft() {
        let later = [Fixture.date(2027, 6, 1)]
        #expect(GoalCalculator.perPayday(remaining: usd(100), paydays: later, today: today,
                                         until: Fixture.date(2027, 1, 1), calendar: cal) == nil)
        #expect(GoalCalculator.perPayday(remaining: usd(0), paydays: [Fixture.date(2026, 11, 28)], today: today,
                                         until: Fixture.date(2027, 1, 1), calendar: cal) == nil)
    }

    @Test func roundsUpSoTheTargetIsMet() throws {
        let paydays = [Fixture.date(2026, 11, 28), Fixture.date(2026, 12, 28), Fixture.date(2027, 1, 28)]
        let p = try #require(GoalCalculator.perPayday(remaining: usd(100), paydays: paydays, today: today,
                                                      until: Fixture.date(2027, 1, 31), calendar: cal))
        #expect(p.amount == usd(33.34))
    }
}
