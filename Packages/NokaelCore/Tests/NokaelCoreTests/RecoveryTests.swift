import Foundation
import Testing
@testable import NokaelCore

struct RecoveryTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test("One deleted payment that matches the difference")
    func oneMatch() {
        let found = GapFinder.explain(gap: -4500, candidates: [(a, -1200), (b, -4500), (c, 300)])
        #expect(found == [b])
    }

    @Test("The fewest payments that add up are chosen")
    func twoMatch() {
        let found = GapFinder.explain(gap: -1500, candidates: [(a, -1200), (b, -500), (c, -300), (d, -1000)])
        #expect(Set(found ?? []) == [a, c] || Set(found ?? []) == [b, d])
        #expect(found?.count == 2)
    }

    @Test("Money in and out together")
    func mixedSigns() {
        let found = GapFinder.explain(gap: 700, candidates: [(a, -300), (b, 1000), (c, 50)])
        #expect(Set(found ?? []) == [a, b])
    }

    @Test("Nothing fits, or no gap")
    func nothing() {
        #expect(GapFinder.explain(gap: -999, candidates: [(a, -1200), (b, -500)]) == nil)
        #expect(GapFinder.explain(gap: 0, candidates: [(a, -1200)]) == nil)
        #expect(GapFinder.explain(gap: -100, candidates: []) == nil)
    }

    @Test("Only the first candidates are tried")
    func limit() {
        var pool = (0..<30).map { _ in (id: UUID(), minor: Int64(-7)) }
        let last = UUID()
        pool.append((last, -12345))
        #expect(GapFinder.explain(gap: -12345, candidates: pool) == nil)
        #expect(GapFinder.explain(gap: -12345, candidates: pool, limit: 40) == [last])
    }

    @Test("Seven daily copies, then one a week for four weeks")
    func keepRules() {
        let cal = Fixture.dubai
        let today = Fixture.date(2026, 11, 26)
        let days = (0..<60).map { cal.date(byAdding: .day, value: -$0, to: today)! }
        let kept = BackupKeep.keep(days, calendar: cal)
        #expect(kept.count == 11)
        for i in 0..<7 { #expect(kept.contains(days[i])) }
        #expect(!kept.contains(days[59]))
        // The older ones are a week or so apart
        let older = kept.subtracting(days.prefix(7)).sorted(by: >)
        for (x, y) in zip(older, older.dropFirst()) {
            let gap = cal.dateComponents([.day], from: y, to: x).day!
            #expect(gap >= 1 && gap <= 7)
        }
        #expect(BackupKeep.keep([], calendar: cal).isEmpty)
        #expect(BackupKeep.keep(Array(days.prefix(3)), calendar: cal).count == 3)
    }
}
