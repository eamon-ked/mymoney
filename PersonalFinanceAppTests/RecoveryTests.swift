//
//  RecoveryTests.swift
//  Nokael Money
//
//  Putting things right after deletions: bringing back what was deleted or stopped,
//  not counting a payment twice, daily copies on the phone, and the health check.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct RecoveryTests {
    static func aed(_ v: Decimal) -> Money { Money(v, currency: "AED") }

    let container: ModelContainer
    let store: LedgerStore
    let bank: LedgerAccountRecord
    var now = LedgerStoreTests.date(2026, 10, 25)

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models),
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let today = now
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { today })
        try store.addStarterCategories()
        bank = try store.createAccount(name: "Current", kind: .bank, opening: Self.aed(1000), openingDate: today)
        try store.updateSettings { $0.onboardingDone = true }
    }

    private func category(_ name: String) -> LedgerAccountRecord {
        store.snapshot.accountRecords.first { $0.name == name }!
    }

    private func spend(_ amount: Decimal, _ memo: String, daysAgo: Int = 0) throws -> UUID {
        let date = LedgerStoreTests.dubai.date(byAdding: .day, value: -daysAgo, to: now)!
        return try store.post(try EntryFactory.expense(Self.aed(amount), from: bank.info, category: category("Groceries").info,
                                                        date: date, memo: memo))
    }

    @Test func deletedPaymentsComeBackAndExplainTheGap() throws {
        let a = try spend(120, "Carrefour", daysAgo: 3)
        let b = try spend(45, "Taxi", daysAgo: 2)
        _ = try spend(30, "Coffee", daysAgo: 1)
        try store.void(a)
        try store.void(b)
        // The bank says 805 (1000 - 120 - 45 - 30); the app shows 970 after the two deletions
        #expect(store.snapshot.balance(bank.id) == Self.aed(970))
        let gap = (Self.aed(805) - store.snapshot.balance(bank.id)).minorUnits
        let candidates = store.restorableEntries.compactMap { r in r.lines.first { $0.accountId == bank.id }.map { (r.id, $0.minorUnits) } }
        let found = try #require(GapFinder.explain(gap: gap, candidates: candidates))
        #expect(Set(found) == [a, b])

        let result = try store.restore(found)
        #expect(result.restored == 2 && result.skipped == 0)
        #expect(store.snapshot.balance(bank.id) == Self.aed(805))
        #expect(store.restorableEntries.isEmpty)
    }

    @Test func anEditedPaymentIsNotOfferedBack() throws {
        let original = try spend(50, "Spinneys")
        try store.replace(original, with: try EntryFactory.expense(Self.aed(60), from: bank.info, category: category("Groceries").info,
                                                                  date: now, memo: "Spinneys"))
        #expect(!store.restorableEntries.contains { $0.id == original })
    }

    @Test func aPaymentAddedAgainIsNotCountedTwice() throws {
        let deleted = try spend(200, "DEWA", daysAgo: 4)
        try store.void(deleted)
        // The same payment came back another way, e.g. from a statement, a day off
        _ = try spend(200, "DEWA BILL", daysAgo: 3)
        #expect(store.alreadyRecorded(like: deleted) != nil)
        let result = try store.restore([deleted])
        #expect(result.restored == 0 && result.skipped == 1)
        #expect(store.snapshot.balance(bank.id) == Self.aed(800))
        // Asked for anyway, it comes back
        #expect(try store.restore([deleted], includingLookAlikes: true).restored == 1)
    }

    @Test func aStoppedBillStartsAgainWithItsDates() throws {
        let rent = PlannedItem(name: "Rent", direction: .outflow, amount: Self.aed(800),
                               schedule: Schedule(start: now, frequency: .monthly(every: 1)), accountId: bank.id)
        try store.savePlannedItem(rent)
        let before = store.snapshot.occurrences.filter { $0.itemId == rent.id }.count
        #expect(before > 0)
        try store.archivePlannedItem(rent.id)
        #expect(store.snapshot.occurrences.filter { $0.itemId == rent.id && $0.dueDate > now }.isEmpty)
        #expect(store.auditTrail.contains { $0.action == "bill.stopped" })

        try store.restartPlannedItem(rent.id)
        #expect(store.snapshot.items.contains { $0.id == rent.id })
        #expect(store.snapshot.occurrences.filter { $0.itemId == rent.id }.count == before)
        #expect(throws: (any Error).self) { try store.restartPlannedItem(rent.id) }
    }

    @Test func releasedSavingsArePutAsideAgain() throws {
        let goal = Reserve(name: "Holiday", amount: Self.aed(300), accountId: bank.id)
        try store.saveReserve(goal)
        try store.releaseReserve(goal.id)
        #expect(!store.snapshot.reserves.contains { $0.id == goal.id })
        try store.restoreReserve(goal.id)
        #expect(store.snapshot.reserves.contains { $0.id == goal.id })
    }

    @Test func aDailyCopyIsKeptAndRestoresCleanly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("copies-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try spend(75, "Lulu")
        let url = try #require(store.saveTodaysCopy(in: folder))
        // Once a day: the first copy of the day is the one kept
        #expect(store.saveTodaysCopy(in: folder) == nil)
        let copies = LedgerStore.localCopies(in: folder)
        #expect(copies.count == 1 && copies[0].automatic)

        let backup = try LedgerStore.readBackup(try Data(contentsOf: url))
        let id = try spend(500, "Mistake")
        try store.void(id)
        try store.restore(backup)
        #expect(store.snapshot.balance(bank.id) == Self.aed(925))
    }

    @Test func oldDailyCopiesThinOut() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("copies-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        var day = LedgerStoreTests.date(2026, 9, 1)
        var clock = day
        let store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { clock })
        for _ in 0..<60 {
            clock = day
            store.saveTodaysCopy(in: folder)
            day = LedgerStoreTests.dubai.date(byAdding: .day, value: 1, to: day)!
        }
        #expect(LedgerStore.localCopies(in: folder).count == 11)
    }

    @Test func theHealthCheckPassesAndCatchesAProblem() throws {
        _ = try spend(20, "Bread")
        #expect(store.healthProblem() == nil)
        // A bill that says it was paid, without the payment
        let rent = PlannedItem(name: "Rent", direction: .outflow, amount: Self.aed(800),
                               schedule: Schedule(start: now, frequency: .monthly(every: 1)), accountId: bank.id)
        try store.savePlannedItem(rent)
        let occ = try #require(store.fetch(OccurrenceRecord.self).first)
        occ.paidMinor = 80000
        try store.commit()
        #expect(store.healthProblem()?.contains("paid") == true)
    }

    @Test func aMergedPaymentSaysWhatItWasMergedInto() throws {
        let typed = try spend(90, "Lunch", daysAgo: 1)
        let other = try spend(90, "LUNCH CAFE", daysAgo: 1)
        let merge = try store.merge(typed, into: other)
        let removal = try #require(store.removal(of: merge.dropped))
        #expect(removal == .merged(into: merge.kept))
        #expect(removal.tag == "Merged")
        // Its money still counts, in the one kept: nothing to bring back, and not a candidate for a bank gap
        #expect(!store.restorableEntries.contains { $0.id == merge.dropped })
        #expect(store.mergedEntries.contains { $0.record.id == merge.dropped })
        #expect(store.snapshot.balance(bank.id) == Self.aed(910))
    }

    @Test func aMergeFromBeforeTheLinkIsStillFound() throws {
        let typed = try spend(64, "Pharmacy", daysAgo: 2)
        let other = try spend(64, "BOOTS PHARMACY", daysAgo: 2)
        let merge = try store.merge(typed, into: other)
        // Merges made by earlier versions left no link on the hidden one
        let away = LedgerStore.mergedAwayAction
        for a in store.fetch(AuditRecord.self, #Predicate { $0.action == away }) { store.context.delete(a) }
        try store.commit()
        #expect(store.removal(of: merge.dropped) == .merged(into: merge.kept))
    }

    @Test func deletedAndChangedAreToldApart() throws {
        let gone = try spend(10, "Gum")
        try store.void(gone, reason: "Typed twice")
        #expect(store.removal(of: gone) == .deleted(reason: "Typed twice"))

        let edited = try spend(30, "Taxi")
        let fresh = try store.replace(edited, with: try EntryFactory.expense(Self.aed(35), from: bank.info, category: category("Groceries").info,
                                                                            date: now, memo: "Taxi"))
        #expect(store.removal(of: edited) == .changed(into: fresh))
        #expect(store.removal(of: fresh) == nil)
    }
}
