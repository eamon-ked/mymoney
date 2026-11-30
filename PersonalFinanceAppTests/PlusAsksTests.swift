//
//  PlusAsksTests.swift
//  Nokael Money
//
//  When the free app asks someone to try Plus: after setup, on day 3 and day 7,
//  after milestones and a statement, then every 3 days. Never with Plus, never
//  before setup, and never twice in a day.
//

import Foundation
import Testing
@testable import PersonalFinanceApp

struct PlusAsksTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return c
    }()
    let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: start)! }
    private func usage(entries: Int = 0, isPlus: Bool = false, setUp: Bool = true, lastImport: Date? = nil) -> PlusAsks.Usage {
        PlusAsks.Usage(isPlus: isPlus, setUp: setUp, firstUse: start, entries: entries, lastImport: lastImport)
    }

    @Test func neverWithPlusOrBeforeSetup() {
        #expect(PlusAsks.next(usage(isPlus: true), memory: .init(), now: start, calendar: cal) == nil)
        #expect(PlusAsks.next(usage(setUp: false), memory: .init(), now: start, calendar: cal) == nil)
    }

    @Test func rightAfterSetupThenNotAgainThatDay() {
        #expect(PlusAsks.next(usage(), memory: .init(), now: start, calendar: cal) == .afterSetup)
        let memory = PlusAsks.Memory(shown: ["afterSetup"], lastShown: start)
        #expect(PlusAsks.next(usage(entries: 5), memory: memory, now: start.addingTimeInterval(3600), calendar: cal) == nil)
    }

    @Test func dayThreeThenDaySeven() {
        var memory = PlusAsks.Memory(shown: ["afterSetup"], lastShown: start)
        #expect(PlusAsks.next(usage(), memory: memory, now: day(1), calendar: cal) == nil)
        #expect(PlusAsks.next(usage(), memory: memory, now: day(3), calendar: cal) == .day3)
        memory.shown.insert("day3"); memory.lastShown = day(3)
        #expect(PlusAsks.next(usage(), memory: memory, now: day(7), calendar: cal) == .day7)
    }

    @Test func milestonesAndAStatement() {
        var memory = PlusAsks.Memory(shown: ["afterSetup", "day3", "day7"], lastShown: day(7))
        #expect(PlusAsks.next(usage(entries: 12), memory: memory, now: day(8), calendar: cal) == .milestone(10))
        memory.shown.formUnion(["milestone-5", "milestone-10"]); memory.lastShown = day(8)
        #expect(PlusAsks.next(usage(entries: 12, lastImport: day(8)), memory: memory, now: day(9), calendar: cal) == .imported)
    }

    @Test func otherwiseEveryThreeDays() {
        let memory = PlusAsks.Memory(shown: ["afterSetup", "day3", "day7"], lastShown: day(10))
        #expect(PlusAsks.next(usage(), memory: memory, now: day(12), calendar: cal) == nil)
        #expect(PlusAsks.next(usage(), memory: memory, now: day(13), calendar: cal) == .onOpen)
    }
}
