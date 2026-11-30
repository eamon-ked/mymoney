//
//  HomeTasks.swift
//  Nokael Money
//
//  Everything that needs the person, in one list, most urgent first. Home
//  shows the top few, each with one button, under Safe to spend.
//

import Foundation
import NokaelCore

enum HomeTask: Identifiable {
    /// Overdue, due today or part paid, with no payment recorded
    case bill(Occurrence)
    /// A payment already recorded that looks like an unpaid bill
    case billLink(BillSuggestion)
    /// Two bills that look like the same payment, kept twice
    case sameBills(PlannedItem, PlannedItem)
    case payday(PlannedItem, Occurrence)
    /// Spent more than the category's budget
    case overspent(LedgerAccountRecord, by: Money)
    /// Spending in categories that have no budget this month, most spent first
    case noBudget([LedgerAccountRecord], total: Money)
    /// Entries saved from Apple Pay, bank messages or Siri, still to check
    case review(count: Int)
    /// Budget money with no job yet, or planned beyond what there is when negative
    case unplanned(Money)
    /// Money with a person that's past its pay-back date, or owed to you untouched for a month.
    /// `balance` is theirs: positive when they owe you, negative when you owe them
    case person(LedgerAccountRecord, balance: Money, due: Date?)
    case stale(LedgerAccountRecord)
    /// The bank's latest message gave a balance the app doesn't match: something was missed or misread
    case bankBalance(LedgerAccountRecord, bank: Money, app: Money)
    case backup(neverSaved: Bool)
    /// Pay, a loan or a bill an imported statement showed, to set up with one tap
    case finding(StatementFinding)
    /// A loan started from a statement, still without what's owed
    case finishLoan(LedgerAccountRecord)
    /// The rest of the picture, after setup let the person straight into Home
    case setUp(SetUpStep)
    /// Free app only: try Plus. Cleared, it comes back a week later.
    case tryPlus

    enum SetUpStep: String {
        case payday, bills
    }

    var id: String {
        switch self {
        case .bill(let o): "bill-\(o.id)"
        case .billLink(let s): "link-\(s.id)"
        case .sameBills(let a, let b): "same-\([a.id.uuidString, b.id.uuidString].sorted().joined(separator: "-"))"
        case .payday(_, let o): "payday-\(o.id)"
        case .overspent(let c, _): "over-\(c.id)"
        case .noBudget: "noBudget"
        case .review: "review"
        case .unplanned: "unplanned"
        case .person(let p, _, _): "person-\(p.id)"
        case .stale(let a): "stale-\(a.id)"
        case .bankBalance(let a, _, _): "bankBalance-\(a.id)"
        case .backup: "backup"
        case .finding(let f): "finding-\(f.id)"
        case .finishLoan(let l): "finishLoan-\(l.id)"
        case .setUp(let step): "setUp-\(step.rawValue)"
        case .tryPlus: "tryPlus"
        }
    }

    /// Home's list for someone on the free app ends with trying Plus, once setup is done
    @MainActor static func all(_ snapshot: FinanceSnapshot, isPlus: Bool) -> [HomeTask] {
        var tasks = all(snapshot)
        let cleared = Set(snapshot.settings.dismissedFindings)
        if !isPlus, snapshot.setupComplete, snapshot.startPlan == nil, !cleared.contains(HomeTask.tryPlus.clearKey(snapshot)) {
            tasks.append(.tryPlus)
        }
        return tasks
    }

    /// Kept with the turned-down findings when someone clears a task
    static let clearedPrefix = "cleared-"

    /// What clearing remembers. It changes when the situation does, so a cleared task only
    /// comes back when there's something new: next month, more entries, a different amount.
    /// Same-bills and set-up keys are their ids, the marks "Both are real" and "Not for me" always used.
    @MainActor func clearKey(_ snapshot: FinanceSnapshot) -> String {
        switch self {
        case .sameBills, .setUp: id
        case .overspent, .noBudget, .unplanned: Self.clearedPrefix + id + "-" + snapshot.monthKey
        case .review(let count): Self.clearedPrefix + "review-\(count)"
        case .person(_, let balance, _): Self.clearedPrefix + id + "-\(balance.minorUnits)"
        case .bankBalance(_, let bank, _): Self.clearedPrefix + id + "-\(bank.minorUnits)"
        case .stale(let a): Self.clearedPrefix + id + "-" + (snapshot.lastConfirmed[a.id].map { "\(Int($0.timeIntervalSince1970))" } ?? "never")
        case .backup: Self.clearedPrefix + "backup-" + snapshot.monthKey
        case .tryPlus:
            // The week it was cleared in, so it's back the week after
            Self.clearedPrefix + "tryPlus-\(snapshot.calendar.component(.yearForWeekOfYear, from: snapshot.today))-\(snapshot.calendar.component(.weekOfYear, from: snapshot.today))"
        default: Self.clearedPrefix + id
        }
    }

    /// In order: money already late, then today, then what's quick to settle, then housekeeping. Cleared ones stay out.
    @MainActor static func all(_ snapshot: FinanceSnapshot) -> [HomeTask] {
        let cleared = Set(snapshot.settings.dismissedFindings)
        return unfiltered(snapshot).filter { !cleared.contains($0.clearKey(snapshot)) }
    }

    @MainActor private static func unfiltered(_ snapshot: FinanceSnapshot) -> [HomeTask] {
        var tasks: [HomeTask] = []
        let suggestions = snapshot.billSuggestions
        let suggested = Set(suggestions.map(\.occurrence.id))
        let bills = snapshot.upcomingBills(days: 1).filter { !suggested.contains($0.id) }
        tasks += bills.filter { snapshot.state(of: $0) == .overdue }.map(HomeTask.bill)
        tasks += bills.filter { [.dueToday, .partiallyPaid].contains(snapshot.state(of: $0)) }.map(HomeTask.bill)
        tasks += suggestions.map(HomeTask.billLink)
        let skipped = Set(snapshot.settings.dismissedFindings)
        tasks += snapshot.duplicateBills.map(HomeTask.sameBills).filter { !skipped.contains($0.id) }

        // Filling in the picture: what a statement showed first, then what's still missing
        let findings = snapshot.statementFindings
        tasks += findings.map(HomeTask.finding)
        tasks += snapshot.unfinishedLoans.map(HomeTask.finishLoan)

        if snapshot.setupComplete, let due = PaydayPlan.dueSalary(snapshot) { tasks.append(.payday(due.item, due.occurrence)) }

        let month = snapshot.monthKey
        let lines = snapshot.budgetCategories.map { ($0, snapshot.budget.line($0.id, month: month)) }
        for (c, line) in lines where line.isOverBudget { tasks.append(.overspent(c, by: line.remaining.magnitude)) }
        let unbudgeted = lines.filter { $0.1.isUnbudgetedSpending }.sorted { $0.1.spent > $1.1.spent }
        if !unbudgeted.isEmpty {
            tasks.append(.noBudget(unbudgeted.map(\.0), total: unbudgeted.map(\.1.spent).sum(snapshot.currency)))
        }

        let waiting = snapshot.entries().filter(\.needsReview).count
        if waiting > 0 { tasks.append(.review(count: waiting)) }

        // While Start here still has "Plan your month" to come, it asks this itself
        let planningOnCard = snapshot.startPlan.map { !$0.steps.contains { $0.step == .budget && $0.done } } ?? false
        if snapshot.setupComplete && !snapshot.expenseCategories.isEmpty && !planningOnCard {
            let unplanned = snapshot.budget.availableToAllocate(month: month)
            if !unplanned.isZero { tasks.append(.unplanned(unplanned)) }
        }

        tasks += people(snapshot)

        var bankChecked = Set<UUID>()
        for a in snapshot.accounts {
            guard let bank = snapshot.bankSays[a.id] else { continue }
            let mine = snapshot.balance(a.id)
            if BankBalanceCheck.gap(bank: bank, app: mine) != nil {
                tasks.append(.bankBalance(a, bank: bank, app: mine))
                bankChecked.insert(a.id)
            }
        }

        tasks += snapshot.accounts.filter { a in
            guard !bankChecked.contains(a.id) else { return false }
            guard a.kind.defaultSpendable || a.spendable else { return false }
            guard let d = snapshot.lastConfirmed[a.id] else { return true }
            return (snapshot.calendar.dateComponents([.day], from: d, to: snapshot.today).day ?? 0) > snapshot.settings.staleAfterDays
        }.map(HomeTask.stale)

        if needsBackup(snapshot) { tasks.append(.backup(neverSaved: snapshot.settings.lastBackupAt == nil)) }

        // Last: what's still missing from the picture, until it's added or turned down.
        // The Start here card asks the same, so these wait while it shows.
        guard snapshot.startPlan == nil else { return tasks }
        if snapshot.hasAccounts, snapshot.nextIncomeDate == nil, !findings.contains(where: { $0.kind == .pay }),
           !skipped.contains("setUp-payday") {
            tasks.append(.setUp(.payday))
        }
        if snapshot.hasAccounts, !snapshot.items.contains(where: { $0.direction == .outflow }),
           !findings.contains(where: { $0.kind != .pay }), !skipped.contains("setUp-bills") {
            tasks.append(.setUp(.bills))
        }
        return tasks
    }

    /// Days without movement before money someone owes you gets a nudge
    static let quietDays = 30

    @MainActor static func people(_ snapshot: FinanceSnapshot) -> [HomeTask] {
        snapshot.accounts.filter { $0.kind == .lent && !$0.archived }.compactMap { p in
            let balance = snapshot.balance(p.id)
            guard !balance.isZero else { return nil }
            if let due = p.owedBackBy {
                return snapshot.calendar.startOfDay(for: due) < snapshot.calendar.startOfDay(for: snapshot.today)
                    ? .person(p, balance: balance, due: due) : nil
            }
            // The empty opening entry a new person gets isn't a movement
            let last = snapshot.entryRecords.first {
                $0.status == .posted && $0.kind != .openingBalance && $0.lines.contains { $0.accountId == p.id }
            }?.date
            guard balance.isPositive, let last,
                  (snapshot.calendar.dateComponents([.day], from: last, to: snapshot.today).day ?? 0) > quietDays else { return nil }
            return .person(p, balance: balance, due: nil)
        }
    }

    /// Once there's real data, remind until a backup is saved, then monthly
    @MainActor static func needsBackup(_ snapshot: FinanceSnapshot) -> Bool {
        guard snapshot.entries().count >= 5 else { return false }
        guard let last = snapshot.settings.lastBackupAt else { return true }
        return (snapshot.calendar.dateComponents([.day], from: last, to: snapshot.today).day ?? 0) > 30
    }
}

// MARK: - Start here

extension FinanceSnapshot {
    /// Marks kept with the turned-down findings, so no new setting is needed and backups carry them
    static let startHereOn = "startHere-on", startHereHidden = "startHere-hidden", startHereBalance = "startHere-balance"

    /// What someone new has done so far. Saying "Not for me" to payday or bills counts as done.
    var startFacts: StartFacts {
        let marks = Set(settings.dismissedFindings)
        let month = monthKey
        return StartFacts(
            balanceChecked: marks.contains(Self.startHereBalance) || accountRecords.contains { $0.lastReconciledAt != nil },
            hasPayday: nextIncomeDate != nil || marks.contains("setUp-payday"),
            hasBills: items.contains { $0.direction == .outflow } || marks.contains("setUp-bills"),
            hasSpending: entries().contains { ![.openingBalance, .reconciliation, .adjustment].contains($0.kind) },
            hasBudget: budgetCategories.contains { budget.line($0.id, month: month).allocated.isPositive },
            hasGoal: !goals.isEmpty)
    }

    /// The card on Home, only for people who set up with it, until they finish or hide it
    var startPlan: StartPlan? {
        let marks = Set(settings.dismissedFindings)
        guard setupComplete, marks.contains(Self.startHereOn), !marks.contains(Self.startHereHidden) else { return nil }
        let plan = GettingStarted.plan(startFacts)
        return plan.isFinished ? nil : plan
    }
}
