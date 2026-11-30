//
//  LedgerStore.swift
//  Nokael Money
//
//  The only place that changes money. Every mutation validates, saves once,
//  writes an audit record and bumps `revision`, so every screen reading the
//  snapshot updates together and nothing is ever stale.
//

import Foundation
import Observation
import SwiftData
import NokaelCore

enum StoreError: LocalizedError, Equatable {
    case invalid(String)
    case notFound

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .notFound: return "That item no longer exists."
        }
    }

    static func from(_ error: Error) -> StoreError {
        if let e = error as? StoreError { return e }
        if let e = error as? EntryForm.AmountProblem { return .invalid(e.message) }
        if let e = error as? LedgerError {
            switch e {
            case .amountMustBePositive: return .invalid("Enter an amount greater than zero.")
            case .sameAccount: return .invalid("Choose two different accounts.")
            case .reasonRequired: return .invalid("Add a short reason so you can find this later.")
            case .wrongAccountKind(let hint): return .invalid(hint + ".")
            case .mixedCurrencies: return .invalid("Both sides need the same currency.")
            case .unbalanced, .noLines, .unknownAccount: return .invalid("This item doesn't add up, so it wasn't saved.")
            }
        }
        if let e = error as? BudgetError {
            switch e {
            case .amountMustBePositive: return .invalid("Enter an amount greater than zero.")
            case .sameCategory: return .invalid("Choose two different categories.")
            case .exceedsAvailable(let available):
                return .invalid("Only \(MoneyFormat.string(available)) is left in that category.")
            }
        }
        return .invalid(error.localizedDescription)
    }
}

@MainActor
@Observable
final class LedgerStore {
    let context: ModelContext
    /// A context doesn't keep its database open by itself; holding it here means work still running
    /// (a category suggestion, say) can never touch records of a database already closed
    private let container: ModelContainer
    /// The phone's calendar, before the week start chosen in Settings is applied
    private let baseCalendar: Calendar
    @ObservationIgnored private var calendarCache: (revision: Int, calendar: Calendar)?
    /// The calendar everything is worked out in: the phone's, starting the week on the day chosen in Settings
    var calendar: Calendar {
        if let calendarCache, calendarCache.revision == revision { return calendarCache.calendar }
        var calendar = baseCalendar
        if let day = (try? context.fetch(FetchDescriptor<SettingsRecord>()))?.first?.firstWeekday, (1...7).contains(day) {
            calendar.firstWeekday = day
        }
        calendarCache = (revision, calendar)
        return calendar
    }
    /// Injectable clock, so tests and previews can fix "today"
    var now: () -> Date

    /// Bumped on every change; everything derived re-reads after it
    private(set) var revision = 0
    @ObservationIgnored private var cached: (revision: Int, day: Date, snapshot: FinanceSnapshot)?

    /// How far ahead bill and income occurrences are kept
    static let horizonDays = 120

    init(context: ModelContext, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.container = context.container
        self.baseCalendar = calendar
        self.now = now
        ensureSettingsAndSystemAccounts()
        if databaseURL != nil { watchSavesAfterErase() }
        try? tidyLoanPayments()
        try? linkExpectedIncome()
    }

    // MARK: - Reading

    /// Reading this ties the caller to `revision`, so views update when settings change
    var settings: SettingsRecord {
        _ = revision
        if let s = try? context.fetch(FetchDescriptor<SettingsRecord>()).first { return s }
        let s = SettingsRecord()
        context.insert(s)
        try? context.save()
        return s
    }

    var currency: String { settings.currency }

    var snapshot: FinanceSnapshot {
        _ = revision
        // A new day makes a new snapshot even with nothing changed, so "today" is never yesterday's
        let day = calendar.startOfDay(for: now())
        if let cached, cached.revision == revision, cached.day == day { return cached.snapshot }
        let s = FinanceSnapshot(store: self)
        cached = (revision, day, s)
        return s
    }

    func fetch<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>? = nil) -> [T] {
        (try? context.fetch(FetchDescriptor<T>(predicate: predicate))) ?? []
    }

    func account(_ id: UUID) -> LedgerAccountRecord? {
        fetch(LedgerAccountRecord.self, #Predicate { $0.id == id }).first
    }

    func entryRecord(_ id: UUID) -> EntryRecord? {
        fetch(EntryRecord.self, #Predicate { $0.id == id }).first
    }

    var equityAccount: LedgerAccountRecord {
        let raw = AccountKind.equity.rawValue
        return fetch(LedgerAccountRecord.self, #Predicate { $0.kindRaw == raw }).first!
    }

    var auditTrail: [AuditRecord] {
        _ = revision
        return ((try? context.fetch(FetchDescriptor<AuditRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? [])
            .filter { $0.action != Self.reversalNoted }
    }

    /// Bookkeeping only, kept out of Change history: which reversal alert undid which charge,
    /// so the same alert arriving again isn't taken for money coming back a second time
    static let reversalNoted = "capture.reversal"

    func noteReversal(key: UUID, undid chargeId: UUID) {
        context.insert(AuditRecord(action: Self.reversalNoted, subjectId: key, summary: chargeId.uuidString))
    }

    /// The charge an earlier copy of this reversal alert already undid
    func reversalHandled(key: UUID) -> UUID? {
        let action = Self.reversalNoted
        return fetch(AuditRecord.self, #Predicate { $0.action == action && $0.subjectId == key }).first.flatMap { UUID(uuidString: $0.summary) }
    }

    // MARK: - Setup

    private func ensureSettingsAndSystemAccounts() {
        let s = settings
        let raw = AccountKind.equity.rawValue
        if fetch(LedgerAccountRecord.self, #Predicate { $0.kindRaw == raw }).isEmpty {
            context.insert(LedgerAccountRecord(name: "Opening balances & adjustments", kind: .equity,
                                               currency: s.currency, isSystem: true))
            try? context.save()
        }
        // Money to and from people moves money without being spending or earning
        let people = fetch(LedgerAccountRecord.self).filter { $0.kind.isCategory && $0.systemRole == nil && $0.name == "Sent to people" }
        for record in people where record.group != LedgerAccountRecord.transfersGroup {
            record.systemRole = "people"
            record.group = LedgerAccountRecord.transfersGroup
        }
        if let role = fetch(LedgerAccountRecord.self).first(where: { $0.systemRole == "people" }),
           role.group != LedgerAccountRecord.transfersGroup {
            role.group = LedgerAccountRecord.transfersGroup
        }
        if context.hasChanges { try? context.save() }
    }

    /// Editable starting categories; the person can rename, archive or add their own
    func addStarterCategories() throws {
        let existing = Set(fetch(LedgerAccountRecord.self).filter { $0.kind.isCategory }.map(\.name))
        let expenses: [(String, String, String, String)] = [
            ("Rent or mortgage", "Essentials", "house.fill", "#5B6CFF"),
            ("Groceries", "Essentials", "cart.fill", "#2BA84A"),
            ("Utilities", "Essentials", "bolt.fill", "#F2A33A"),
            ("Transport", "Essentials", "car.fill", "#3A7BD5"),
            ("Phone & internet", "Essentials", "wifi", "#5AC8FA"),
            ("Dining out", "Lifestyle", "fork.knife", "#E4572E"),
            ("Entertainment", "Lifestyle", "film.fill", "#AF52DE"),
            ("Shopping", "Lifestyle", "bag.fill", "#FF2D55"),
            ("Health", "Other", "heart.fill", "#FF3B30"),
            ("Interest & fees", "Other", "percent", "#8E8E93"),
            ("Sent to people", LedgerAccountRecord.transfersGroup, "person.2.fill", "#FF9500"),
            ("Other spending", "Other", "ellipsis.circle.fill", "#8E8E93")
        ]
        for (i, c) in expenses.enumerated() where !existing.contains(c.0) {
            context.insert(LedgerAccountRecord(name: c.0, kind: .expense, currency: currency, colorHex: c.3,
                                               icon: c.2, group: c.1, sortOrder: i))
        }
        for (i, name) in ["Salary", "Other income"].enumerated() where !existing.contains(name) {
            context.insert(LedgerAccountRecord(name: name, kind: .income, currency: currency, colorHex: "#2BA84A",
                                               icon: "arrow.down.circle.fill", sortOrder: i))
        }
        _ = fromPeopleCategory
        try commit()
    }

    // MARK: - Accounts and categories

    @discardableResult
    func createAccount(name: String, kind: AccountKind, opening: Money, openingDate: Date,
                       institution: String? = nil, colorHex: String = "#3A7BD5") throws -> LedgerAccountRecord {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Give the account a name.") }
        guard kind.isBalanceSheet else { throw StoreError.invalid("Choose an account type.") }
        let order = fetch(LedgerAccountRecord.self).filter { $0.kind.isBalanceSheet }.count
        let record = LedgerAccountRecord(name: trimmed, kind: kind, currency: currency, colorHex: colorHex,
                                         icon: AccountStyle.icon(for: kind), institution: institution, sortOrder: order)
        context.insert(record)
        let entry = try EntryFactory.openingBalance(opening, for: record.info, equity: equityAccount.info, date: openingDate)
        insert(entry, notes: "")
        context.insert(AuditRecord(action: "account.created", subjectId: record.id,
                                   summary: "Opened \(trimmed) with \(MoneyFormat.string(opening))"))
        if settings.lastUsedAccountId == nil, kind.defaultSpendable { settings.lastUsedAccountId = record.id }
        try commit()
        return record
    }

    /// The balance as the person types it: what's in the account, or for a card
    /// or loan what's owed, which the ledger keeps as a negative balance
    @discardableResult
    func addAccount(name: String, kind: AccountKind, balance: Money, openingDate: Date,
                    institution: String? = nil, colorHex: String = "#3A7BD5") throws -> LedgerAccountRecord {
        try createAccount(name: name, kind: kind, opening: kind.isLiability ? balance.magnitude.negated : balance,
                          openingDate: openingDate, institution: institution, colorHex: colorHex)
    }

    func updateAccount(_ record: LedgerAccountRecord, _ change: (LedgerAccountRecord) -> Void) throws {
        let wasArchived = record.archived
        change(record)
        record.updatedAt = now()
        if record.archived != wasArchived {
            context.insert(AuditRecord(action: record.archived ? "account.archived" : "account.restored",
                                       subjectId: record.id, summary: record.name))
        }
        try commit()
    }

    @discardableResult
    /// `policy` and `reserve` apply to spending categories only
    func createCategory(name: String, kind: AccountKind, group: String, icon: String = "tag.fill",
                        colorHex: String = "#8E8E93", policy: RolloverPolicy? = nil,
                        reserve: Bool? = nil) throws -> LedgerAccountRecord {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Give the category a name.") }
        guard kind.isCategory else { throw StoreError.invalid("Categories are for income or spending.") }
        let order = fetch(LedgerAccountRecord.self).filter { $0.kind == kind }.count
        let record = LedgerAccountRecord(name: trimmed, kind: kind, currency: currency, colorHex: colorHex,
                                         icon: icon, group: group, sortOrder: order)
        if kind == .expense {
            if let policy { record.policy = policy }
            if let reserve { record.reserveInSafeToSpend = reserve }
        }
        context.insert(record)
        try commit()
        return record
    }

    /// A new category, or changes to `editing`, as the category form fills them in
    @discardableResult
    func saveCategory(_ editing: LedgerAccountRecord?, name: String, isIncome: Bool, group: String,
                      policy: RolloverPolicy, reserve: Bool, icon: String, colorHex: String) throws -> LedgerAccountRecord {
        guard let editing else {
            return try createCategory(name: name, kind: isIncome ? .income : .expense, group: group, icon: icon,
                                      colorHex: colorHex, policy: policy, reserve: reserve)
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Give the category a name.") }
        try updateAccount(editing) {
            $0.name = trimmed
            $0.group = group
            $0.policy = policy
            $0.reserveInSafeToSpend = reserve
            $0.icon = icon
            $0.colorHex = colorHex
        }
        return editing
    }

    // MARK: - Entries

    /// Saves an entry once. Saving the same idempotency key again returns the
    /// existing entry instead of creating a duplicate (double taps, retries).
    @discardableResult
    func post(_ entry: Entry, notes: String = "") throws -> UUID {
        let id = try stage(entry, notes: notes)
        try commit()
        return id
    }

    /// Inserts without saving, so a batch can be committed (or rolled back) as one
    private func stage(_ entry: Entry, notes: String = "") throws -> UUID {
        let key = entry.idempotencyKey
        if let existing = fetch(EntryRecord.self, #Predicate { $0.idempotencyKey == key }).first {
            guard existing.status == .void else { return existing.id }
            // Deleted, then added again on purpose (a statement row re-imported):
            // the deleted one gives up its key so the new one can be saved
            existing.idempotencyKey = UUID()
        }
        do { try EntryFactory.validate(entry) } catch { throw StoreError.from(error) }
        insert(entry, notes: notes)
        if let occurrenceId = entry.occurrenceId { applyPayment(of: entry, to: occurrenceId) }
        if let funding = entry.lines.first(where: { account($0.accountId)?.kind.defaultSpendable == true })?.accountId,
           entry.kind == .expense {
            settings.lastUsedAccountId = funding
        }
        return entry.id
    }

    // MARK: - Statement import

    struct ImportedRow {
        enum Target: Hashable {
            case category(UUID)
            /// Money moved to or from another of the person's accounts
            case transfer(UUID)
            /// Pays this bill (only for money out)
            case bill(UUID)
        }
        let date: Date
        let memo: String
        /// Signed, from the imported account's point of view
        let amount: Money
        let target: Target
        let key: UUID
    }

    /// Adds statement rows to one account. Category and transfer rows are saved
    /// together, all or nothing; bill payments go through `pay` so debts split.
    /// Returns how many rows were new (a row already saved is left alone).
    @discardableResult
    /// Whether a statement has ever been imported into this account. Read from the change history,
    /// which backups carry, so restoring doesn't hand out another free import.
    func hasImportedStatement(into accountId: UUID) -> Bool {
        let action = "statement.imported"
        return !fetch(AuditRecord.self, #Predicate { $0.action == action && $0.subjectId == accountId }).isEmpty
    }

    func importRows(_ rows: [ImportedRow], into accountId: UUID) throws -> Int {
        // Every row, bill payment and loan instalment is saved together, or none are
        try inOneSave { try importRowsInBatch(rows, into: accountId) }
    }

    private func importRowsInBatch(_ rows: [ImportedRow], into accountId: UUID) throws -> Int {
        guard let account = account(accountId) else { throw StoreError.notFound }
        let keys = rows.map(\.key)
        let saved = Set(fetch(EntryRecord.self, #Predicate { keys.contains($0.idempotencyKey) })
            .filter { $0.status == .posted }.map(\.idempotencyKey))
        let bills = rows.filter { if case .bill = $0.target { return true } else { return false } }
        // Money out to a loan is an instalment: split into interest and principal like Pay a loan
        var instalments: [(row: ImportedRow, loanId: UUID)] = []
        do {
            for row in rows {
                let size = row.amount.magnitude
                switch row.target {
                case .category(let id):
                    guard let category = self.account(id) else { throw StoreError.notFound }
                    let entry = row.amount.isNegative
                        ? try EntryFactory.expense(size, from: account.info, category: category.info, date: row.date, memo: row.memo, key: row.key)
                        : try EntryFactory.income(size, to: account.info, category: category.info, date: row.date, memo: row.memo, key: row.key)
                    _ = try stage(entry)
                case .transfer(let id):
                    guard let other = self.account(id) else { throw StoreError.notFound }
                    if row.amount.isNegative, other.kind == .loan, account.kind.isAsset {
                        instalments.append((row, id))
                        continue
                    }
                    let entry = row.amount.isNegative
                        ? try EntryFactory.transfer(size, from: account.info, to: other.info, date: row.date, memo: row.memo, key: row.key)
                        : try EntryFactory.transfer(size, from: other.info, to: account.info, date: row.date, memo: row.memo, key: row.key)
                    _ = try stage(entry)
                case .bill:
                    continue
                }
            }
        } catch {
            context.rollback()
            throw StoreError.from(error)
        }
        context.insert(AuditRecord(action: "statement.imported", subjectId: accountId,
                                   summary: "Imported \(rows.count) statement rows into \(account.name)"))
        settings.lastStatementImportAt = now()
        try commit()
        try linkExpectedIncome()
        for row in bills {
            guard case .bill(let occurrenceId) = row.target else { continue }
            try pay(occurrenceId: occurrenceId, amount: row.amount.magnitude, accountId: accountId, categoryId: nil,
                    date: row.date, key: row.key)
        }
        for (row, loanId) in instalments {
            guard let loan = self.account(loanId) else { continue }
            let amount = row.amount.magnitude
            let split = DebtCalculator.split(payment: amount, owed: snapshot.balance(loanId).negated,
                                             annualRateBps: loan.debtRateBps ?? 0)
            if split.overpaid.isPositive {
                // More than is owed: keep it as a plain transfer rather than refuse the row
                let entry = try EntryFactory.transfer(amount, from: account.info, to: loan.info, date: row.date, memo: row.memo, key: row.key)
                _ = try post(entry)
            } else {
                try payDebt(loanId, from: accountId, amount: amount, interest: split.interest, fees: .zero(amount.currency),
                            date: row.date, key: row.key)
            }
        }
        pairOwnTransfers()
        return rows.filter { !saved.contains($0.key) }.count
    }

    /// Edits keep history: the original is voided, a replacement posted, and both linked
    @discardableResult
    func replace(_ originalId: UUID, with replacement: Entry, notes: String = "") throws -> UUID {
        guard let original = entryRecord(originalId) else { throw StoreError.notFound }
        let before = original.entry
        let fresh = try stageReplacement(originalId, with: replacement, notes: notes)
        context.insert(AuditRecord(action: "entry.edited", subjectId: fresh.id,
                                   summary: "Changed \"\(before.memo)\" (\(describe(before))) to \(describe(fresh))"))
        try commit()
        return fresh.id
    }

    /// Swaps an entry for its corrected version without saving, so several can be committed as one
    private func stageReplacement(_ originalId: UUID, with replacement: Entry, notes: String) throws -> Entry {
        guard let original = entryRecord(originalId), original.status == .posted else { throw StoreError.notFound }
        do { try EntryFactory.validate(replacement) } catch { throw StoreError.from(error) }
        let before = original.entry
        // An edited bill payment follows the same rule as a new one: no more than is left on the bill,
        // counting what's left once this payment's old amount is taken off. Checked before anything changes.
        if let occId = replacement.occurrenceId ?? before.occurrenceId,
           let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occId }).first, let item = plannedItem(occ.itemId) {
            var o = occ.occurrence
            if before.occurrenceId == occId { o.removePayment(entryId: original.id, amount: paymentAmount(of: before, direction: item.direction)) }
            try checkNotOverpaying(o, item: item, by: paymentAmount(of: replacement, direction: item.direction))
        }
        original.status = .void
        original.updatedAt = now()
        if let occ = original.occurrenceId { removePayment(of: before, from: occ) }
        var fresh = replacement
        if fresh.occurrenceId == nil { fresh.occurrenceId = before.occurrenceId }
        let record = insert(fresh, notes: notes)
        record.replacesId = originalId
        // Editing an automatic entry counts as reviewing it
        record.sourceRaw = original.sourceRaw
        record.cardHint = original.cardHint
        // How it arrived stays with it, so a later alert for the same movement is still recognised
        record.reference = original.reference
        record.alsoFromRaw = original.alsoFromRaw
        if let occ = fresh.occurrenceId { applyPayment(of: fresh, to: occ) }
        return fresh
    }

    func void(_ entryId: UUID, reason: String? = nil) throws {
        guard let record = entryRecord(entryId), record.status == .posted else { throw StoreError.notFound }
        // The day's first deletion keeps a copy of how things were, in case it was a mistake
        saveTodaysCopy()
        let entry = record.entry
        record.status = .void
        record.updatedAt = now()
        if let occ = record.occurrenceId { removePayment(of: entry, from: occ) }
        context.insert(AuditRecord(action: "entry.voided", subjectId: entryId,
                                   summary: "Deleted \"\(entry.memo)\" (\(describe(entry)))", reason: reason))
        try commit()
    }

    // MARK: - Automatic entries

    /// Saves an entry that arrived by itself (Apple Pay, a bank SMS, Siri)
    @discardableResult
    func postCaptured(_ entry: Entry, source: Capture.Source, cardHint: String?, needsReview: Bool,
                      reference: String? = nil, reviewReason: String? = nil) throws -> UUID {
        let key = entry.idempotencyKey
        if let existing = fetch(EntryRecord.self, #Predicate { $0.idempotencyKey == key }).first {
            guard existing.status == .void else { return existing.id }
            // Deleted, then the same alert arrived again: save it, don't report the deleted one as saved
            existing.idempotencyKey = UUID()
        }
        do { try EntryFactory.validate(entry) } catch { throw StoreError.from(error) }
        let record = insert(entry, notes: "")
        record.sourceRaw = source.rawValue
        record.cardHint = cardHint
        record.needsReview = needsReview
        record.reference = reference
        record.reviewReason = needsReview ? reviewReason : nil
        context.insert(AuditRecord(action: "entry.captured", subjectId: entry.id,
                                   summary: "\(source.title) added \"\(entry.memo)\" (\(describe(entry)))"))
        try commit()
        return entry.id
    }

    /// Reasons the app gives when it removes an automatic entry itself, so the same alert arriving again
    /// isn't saved a second time
    static let pairedReason = "The same money as the transfer from"
    static let reversedReason = "The bank reversed this charge"

    /// The entry an alert with this key already became, if it's still in effect: the entry itself, what it was
    /// edited or turned into, or an entry the app removed as part of a transfer or reversal. nil when the
    /// person deleted it, so the alert arriving again is saved again.
    func capturedBefore(key: UUID) -> UUID? {
        guard var record = fetch(EntryRecord.self, #Predicate { $0.idempotencyKey == key }).first else { return nil }
        for _ in 0..<20 {
            if record.status == .posted { return record.id }
            let id = record.id
            if let next = fetch(EntryRecord.self, #Predicate { $0.replacesId == id }).first {
                record = next
                continue
            }
            let voided = "entry.voided"
            let reasons = fetch(AuditRecord.self, #Predicate { $0.action == voided && $0.subjectId == id }).compactMap(\.reason)
            return reasons.contains { $0.hasPrefix(Self.pairedReason) || $0.hasPrefix(Self.reversedReason) } ? id : nil
        }
        return nil
    }

    /// The same purchase arrived again from somewhere else; keep what's new
    /// Notes that a bank message reached the app and what became of it (never the message itself),
    /// so the person can see their automation is running
    func noteBankMessage(from sender: String?, outcome: String) {
        let from = sender.flatMap { $0.isEmpty ? nil : $0 } ?? "an unknown sender"
        context.insert(AuditRecord(action: "sms.read", subjectId: UUID(), summary: "From \(from): \(outcome)"))
        try? commit()
    }

    /// Notes that a Wallet tap reached the app and what became of it (never the shop or amount),
    /// so the person can see their Transaction automation is running
    func noteCardPurchase(card: String?, outcome: String) {
        let on = card.flatMap { $0.isEmpty ? nil : $0 } ?? "an unnamed card"
        context.insert(AuditRecord(action: "applepay.read", subjectId: UUID(), summary: "On \(on): \(outcome)"))
        try? commit()
    }

    /// Keeps what became of one automatic capture, step by step (never the message itself), trimming the
    /// oldest so only the last 40 are kept
    func noteCaptureTrace(_ trace: CaptureTrace) {
        let action = CaptureTrace.action
        context.insert(AuditRecord(action: action, subjectId: trace.entryId ?? UUID(), summary: trace.headline,
                                   reason: trace.encoded))
        let descriptor = FetchDescriptor<AuditRecord>(predicate: #Predicate { $0.action == action },
                                                      sortBy: [SortDescriptor(\.date, order: .reverse)])
        for old in ((try? context.fetch(descriptor)) ?? []).dropFirst(40) { context.delete(old) }
        try? commit()
    }

    var captureTraces: [CaptureTrace] {
        _ = revision
        let action = CaptureTrace.action
        let descriptor = FetchDescriptor<AuditRecord>(predicate: #Predicate { $0.action == action },
                                                      sortBy: [SortDescriptor(\.date, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap { CaptureTrace(audit: $0) }
    }

    var lastBankMessage: AuditRecord? { lastAudit("sms.read") }
    var lastCardPurchase: AuditRecord? { lastAudit("applepay.read") }

    private func lastAudit(_ action: String) -> AuditRecord? {
        _ = revision
        var descriptor = FetchDescriptor<AuditRecord>(predicate: #Predicate { $0.action == action },
                                                      sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Another source told of an entry already saved: remember it, so a third alert can't join it too
    func enrichCaptured(_ entryId: UUID, cardHint: String?, from source: Capture.Source? = nil, reference: String? = nil) throws {
        guard let record = entryRecord(entryId) else { throw StoreError.notFound }
        if record.cardHint == nil, let cardHint { record.cardHint = cardHint }
        if let source, record.sourceRaw != source.rawValue { record.alsoFromRaw = source.rawValue }
        if record.reference == nil, let reference { record.reference = reference }
        try commit()
    }

    static let joinedAlertsReason = "Two alerts for this amount at this shop were joined into one. If you paid twice, add the second payment."

    /// Says why an automatic entry is waiting for a look
    func noteReviewReason(_ entryId: UUID, _ reason: String) throws {
        guard let record = entryRecord(entryId), record.needsReview, record.reviewReason != reason else { return }
        record.reviewReason = reason
        record.updatedAt = now()
        try commit()
    }

    func markReviewed(_ entryId: UUID) throws {
        guard let record = entryRecord(entryId), record.needsReview else { return }
        record.needsReview = false
        record.reviewReason = nil
        record.updatedAt = now()
        try commit()
    }

    func markAllReviewed() throws {
        for record in fetch(EntryRecord.self, #Predicate { $0.needsReview }) { record.needsReview = false }
        try commit()
    }

    /// The account a Wallet card or card number belongs to, once the person said so
    func linkedAccount(forCard hint: String) -> UUID? {
        let key = CardLinkRecord.key(hint)
        guard let id = fetch(CardLinkRecord.self, #Predicate { $0.hint == key }).first?.accountId,
              let account = account(id), !account.archived else { return nil }
        return id
    }

    func linkCard(_ hint: String, to accountId: UUID) throws {
        let key = CardLinkRecord.key(hint)
        guard !key.isEmpty else { return }
        if let existing = fetch(CardLinkRecord.self, #Predicate { $0.hint == key }).first {
            existing.accountId = accountId
        } else {
            context.insert(CardLinkRecord(hint: hint, accountId: accountId))
        }
        try commit()
        // Now that the account is known, halves of a move between your accounts saved from its messages can be joined
        let since = now().addingTimeInterval(-3 * 86_400)
        for record in fetch(EntryRecord.self, #Predicate { $0.cardHint == hint && $0.date >= since })
        where record.status == .posted && record.sourceRaw != nil {
            let id = record.lines.contains(where: { $0.accountId == accountId }) ? record.id : moveGuessed(record, to: accountId)
            if let id {
                settleAccountQuestion(id, digits: hint.filter(\.isNumber))
                _ = pairOwnTransfer(id)
            }
        }
        try commit()
    }

    /// The person said whose these digits are: the entry's question about them is answered. Any other
    /// question it has (a possible double payment) stays.
    private func settleAccountQuestion(_ entryId: UUID, digits: String) {
        guard let record = entryRecord(entryId), record.needsReview, !digits.isEmpty,
              record.reviewReason?.contains(digits) == true else { return }
        record.needsReview = false
        record.reviewReason = nil
        record.updatedAt = now()
    }

    /// An unchecked automatic entry in a guessed account goes to the account the person just said its number is
    private func moveGuessed(_ record: EntryRecord, to accountId: UUID) -> UUID? {
        guard record.needsReview, [.expense, .income].contains(record.kind), let own = ownLine(of: record),
              own.accountId != accountId, let target = account(accountId),
              let category = record.lines.compactMap({ account($0.accountId) }).first(where: { $0.kind.isCategory }) else { return nil }
        let amount = Money(minorUnits: abs(own.minorUnits), currency: own.currency)
        let reason = record.reviewReason
        guard let entry = try? (record.kind == .expense
                ? EntryFactory.expense(amount, from: target.info, category: category.info, date: record.date, memo: record.memo, key: UUID())
                : EntryFactory.income(amount, to: target.info, category: category.info, date: record.date, memo: record.memo, key: UUID())),
              let fresh = try? replace(record.id, with: entry, notes: record.notes), let moved = entryRecord(fresh) else { return nil }
        moved.needsReview = true
        moved.reviewReason = reason
        try? commit()
        return fresh
    }

    /// How an account's digits from an alert are kept among the card links ("account 730001")
    static func accountLinkKey(_ digits: String) -> String { "account \(digits)" }

    /// The account an alert's account digits belong to: one the person chose, else the only account whose
    /// number (from a statement) or name ends with them. nil when it can't be told, never a guess.
    func accountMatching(digits: String) -> UUID? {
        if let linked = linkedAccount(forCard: Self.accountLinkKey(digits)) { return linked }
        let own = fetch(LedgerAccountRecord.self).filter { $0.kind.isBalanceSheet && $0.kind != .lent && !$0.archived }
        func trailingDigits(_ text: String) -> String { String(text.reversed().prefix { $0.isNumber }.reversed()) }
        // A saved account number is the surest; it decides before any name ending in the same digits.
        // Every digit both show is compared, and two that could both fit mean asking, never a guess.
        let numbered = own.compactMap { a in a.accountNumber.flatMap(AccountNumber.normalized).map { (id: a.id, number: $0) } }
        let fits = numbered.filter { AccountNumber.agrees($0.number, digits) }
        if fits.count == 1 { return fits[0].id }
        guard fits.isEmpty else { return nil }
        // "Account …0001" made from an imported statement, or digits typed with the bank's name ("City Bank 4821"),
        // when the account has no number of its own that says otherwise
        let unnumbered = own.filter { $0.accountNumber.flatMap(AccountNumber.normalized) == nil }
        let named = unnumbered.compactMap { a -> (id: UUID, number: String)? in
            let tail = trailingDigits(a.name)
            if tail.count >= AccountNumber.minimumDigits { return (a.id, tail) }
            return a.institution.map(trailingDigits).flatMap(AccountNumber.normalized).map { (a.id, $0) }
        }
        let guesses = named.filter { AccountNumber.agrees($0.number, digits) }
        return guesses.count == 1 ? guesses[0].id : nil
    }

    /// The person's own account number for an account, typed or read from a statement; nil clears it
    func setAccountNumber(_ accountId: UUID, typed text: String?) throws {
        guard let record = account(accountId) else { throw StoreError.notFound }
        let number = text.flatMap(AccountNumber.normalized)
        guard number != record.accountNumber else { return }
        record.accountNumber = number
        record.updatedAt = now()
        try commit()
        guard let number else { return }
        // Recent automatic entries whose digits now point here move to it, and halves of a move join up
        let since = now().addingTimeInterval(-3 * 86_400)
        for entry in fetch(EntryRecord.self, #Predicate { $0.date >= since })
        where entry.status == .posted && entry.sourceRaw != nil && entry.needsReview {
            guard let hint = entry.cardHint, hint.hasPrefix("account "),
                  AccountNumber.agrees(number, String(hint.dropFirst(8))),
                  accountMatching(digits: String(hint.dropFirst(8))) == accountId else { continue }
            let id = entry.lines.contains(where: { $0.accountId == accountId }) ? entry.id : moveGuessed(entry, to: accountId)
            if let id {
                settleAccountQuestion(id, digits: String(hint.dropFirst(8)))
                _ = pairOwnTransfer(id)
            }
        }
        try commit()
    }

    /// Other accounts whose numbers can't be told apart from this one
    func accountNumberClashes(_ text: String, for accountId: UUID?) -> [LedgerAccountRecord] {
        let others = fetch(LedgerAccountRecord.self).filter { $0.id != accountId && !$0.archived && $0.kind.isBalanceSheet }
        let numbered = others.compactMap { a in a.accountNumber.flatMap(AccountNumber.normalized).map { (id: a.id, number: $0) } }
        let ids = Set(AccountNumber.clashes(text, with: numbered))
        return others.filter { ids.contains($0.id) }
    }

    func linkAccount(digits: String, to accountId: UUID) throws {
        try linkCard(Self.accountLinkKey(digits), to: accountId)
    }

    func unlinkCard(_ hint: String) throws {
        let key = CardLinkRecord.key(hint)
        for link in fetch(CardLinkRecord.self, #Predicate { $0.hint == key }) { context.delete(link) }
        try commit()
    }

    @discardableResult
    private func insert(_ entry: Entry, notes: String) -> EntryRecord {
        let record = EntryRecord(from: entry, notes: notes)
        context.insert(record)
        for line in entry.lines {
            let l = LineRecord(line)
            context.insert(l)
            l.entry = record
        }
        return record
    }

    private func describe(_ entry: Entry) -> String {
        let moved = entry.lines.filter { $0.amount.isPositive }.map(\.amount).sum(entry.lines.first?.amount.currency ?? currency)
        return MoneyFormat.string(moved) + " on " + entry.date.formatted(date: .abbreviated, time: .omitted)
    }

    // MARK: - Reconciliation

    /// Marks everything up to the statement date reconciled. If the ledger and
    /// statement differ, an adjustment is posted only with a reason.
    func reconcile(accountId: UUID, statementDate: Date, statementBalance: Money, reason: String?,
                   leavingOut: Set<UUID> = []) throws {
        guard let account = account(accountId) else { throw StoreError.notFound }
        let check = Reconciler.check(ledger: snapshot.ledger, accountId: accountId, statementDate: statementDate,
                                     statementBalance: statementBalance)
        if !check.matches {
            do {
                if let fix = try Reconciler.adjustment(for: check, account: account.info, equity: equityAccount.info,
                                                       reason: reason ?? "") {
                    insert(fix, notes: "")
                }
            } catch { throw StoreError.from(error) }
        }
        // Entries the statement doesn't show yet stay open, to be checked against the next one
        let ids = Set(check.unreconciled.map(\.id)).subtracting(leavingOut)
        for record in fetch(EntryRecord.self) where ids.contains(record.id) {
            // Only this account's side: the other side of a transfer waits for its own statement
            if record.reconciledInIds.isEmpty, record.cleared == .reconciled {
                // Checked before sides were kept apart: it counted as checked everywhere, so it stays so
                record.reconciledInIds = record.lines.map(\.accountId).filter { self.account($0)?.kind.isBalanceSheet == true }
            }
            if !record.reconciledInIds.contains(accountId) { record.reconciledInIds.append(accountId) }
            let sides = Set(record.lines.map(\.accountId).filter { self.account($0)?.kind.isBalanceSheet == true })
            record.cleared = sides.isSubset(of: record.reconciledInIds) ? .reconciled : .cleared
            record.updatedAt = now()
        }
        account.lastReconciledAt = now()
        context.insert(AuditRecord(action: "account.reconciled", subjectId: accountId,
                                   summary: check.matches
                                       ? "Matched statement of \(MoneyFormat.string(statementBalance))"
                                       : "Adjusted by \(MoneyFormat.string(check.difference)) to match statement",
                                   reason: check.matches ? nil : reason))
        try commit()
    }

    // MARK: - Budget

    /// Turns a category on or off. Off, it leaves the budget and the add screen, and its plan from this month on
    /// goes back to "not planned"; what was spent in it stays in the history. On, it comes back with no plan.
    func setCategoryInUse(_ categoryId: UUID, _ inUse: Bool) throws {
        guard let category = account(categoryId), category.kind.isCategory, !category.isSystem else { throw StoreError.notFound }
        guard category.systemRole == nil else { throw StoreError.invalid("The app uses \(category.name) itself, so it stays on.") }
        guard category.archived == inUse else { return }
        try inOneSave {
            if !inUse {
                let thisMonth = snapshot.monthKey
                let months = Set(fetch(AllocationRecord.self).filter { $0.categoryId == categoryId && $0.month >= thisMonth }.map(\.month))
                for month in months { try setAllocation(.zero(category.currency), categoryId: categoryId, month: month) }
            }
            try updateAccount(category) { $0.archived = !inUse }
        }
    }

    /// Sets a category's plan for a month by recording the change from the current amount
    func setAllocation(_ amount: Money, categoryId: UUID, month: String) throws {
        guard !amount.isNegative else { throw StoreError.invalid("The plan can't be negative.") }
        let current = snapshot.budget.allocated(categoryId, month: month)
        let delta = amount - current
        guard !delta.isZero else { return }
        context.insert(AllocationRecord(categoryId: categoryId, month: month, amount: delta))
        try commit()
    }

    func moveAllocation(_ amount: Money, from source: UUID, to destination: UUID, month: String,
                        allowOverdraw: Bool = false) throws {
        let changes: [Allocation]
        do {
            changes = try snapshot.budget.move(amount, from: source, to: destination, month: month, allowOverdraw: allowOverdraw)
        } catch { throw StoreError.from(error) }
        let moveId = UUID()
        for c in changes {
            context.insert(AllocationRecord(categoryId: c.categoryId, month: c.month, amount: c.amount, moveId: moveId))
        }
        try commit()
    }

    func copyPlan(from previous: String, to month: String) throws {
        for a in snapshot.budget.copyPlan(from: previous, to: month) {
            context.insert(AllocationRecord(categoryId: a.categoryId, month: a.month, amount: a.amount, note: "Copied from \(previous)"))
        }
        try commit()
    }

    // MARK: - Bills and expected income

    /// `reminderDays`: days before each due date to remind, negative for never; nil keeps the current choice.
    /// `isTrial` likewise; nil keeps it.
    func savePlannedItem(_ item: PlannedItem, reminderDays: Int? = nil, isTrial: Bool? = nil) throws {
        guard !item.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw StoreError.invalid("Give it a name.") }
        guard item.amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        let id = item.id
        if let record = fetch(PlannedItemRecord.self, #Predicate { $0.id == id }).first {
            record.update(from: item)
            if let reminderDays { record.reminderDaysBefore = reminderDays }
            if let isTrial { record.isTrial = isTrial }
        } else {
            let record = PlannedItemRecord(item)
            if let reminderDays { record.reminderDaysBefore = reminderDays }
            record.isTrial = isTrial ?? false
            context.insert(record)
        }
        regenerateOccurrences(for: item)
        try commit()
    }

    /// "Your pay" in setup: the salary as expected income into the first
    /// everyday account, and how often pay comes for planning until payday
    func setUpSalary(_ amount: Money, every frequency: Frequency, nextPayday: Date) throws {
        guard amount.isPositive else { throw StoreError.invalid("Enter your usual pay, or skip.") }
        let item = PlannedItem(name: "Salary", direction: .inflow, amount: amount,
                               schedule: Schedule(start: calendar.startOfDay(for: nextPayday).addingTimeInterval(12 * 3600),
                                                  frequency: frequency),
                               accountId: snapshot.accounts.first { $0.spendable }?.id,
                               categoryId: snapshot.incomeCategories.first?.id)
        try savePlannedItem(item)
        try updateSettings { $0.payFrequencyData = try? JSONEncoder().encode(frequency) }
    }

    /// Takes a bill away as if it had never been added: for undoing the add, when nothing has paid it
    func deletePlannedItem(_ id: UUID) throws {
        guard let record = fetch(PlannedItemRecord.self, #Predicate { $0.id == id }).first else { return }
        let occurrences = fetch(OccurrenceRecord.self, #Predicate { $0.itemId == id })
        guard occurrences.allSatisfy({ $0.paidMinor == 0 }) else { archive(record); try commit(); return }
        for occ in occurrences { context.delete(occ) }
        context.delete(record)
        try commit()
    }

    /// The bill's occurrence due on that day, if one is planned
    func occurrence(of itemId: UUID, on date: Date) -> UUID? {
        fetch(OccurrenceRecord.self, #Predicate { $0.itemId == itemId })
            .first { calendar.isDate($0.dueDate, inSameDayAs: date) }?.id
    }

    /// The live entry a request key saved, if it already did
    func postedEntry(key: UUID) -> UUID? {
        fetch(EntryRecord.self, #Predicate { $0.idempotencyKey == key }).first { $0.status == .posted }?.id
    }

    func archivePlannedItem(_ id: UUID) throws {
        guard let record = fetch(PlannedItemRecord.self, #Predicate { $0.id == id }).first else { throw StoreError.notFound }
        archive(record)
        context.insert(AuditRecord(action: "bill.stopped", subjectId: id, summary: "Stopped \(record.name)"))
        try commit()
    }

    /// A stopped bill or expected income starts again; its dates from today are worked out afresh
    func restartPlannedItem(_ id: UUID) throws {
        guard let record = fetch(PlannedItemRecord.self, #Predicate { $0.id == id }).first, record.archived else {
            throw StoreError.notFound
        }
        record.archived = false
        record.updatedAt = now()
        regenerateOccurrences(for: record.item)
        context.insert(AuditRecord(action: "bill.restarted", subjectId: id, summary: "Started \(record.name) again"))
        try commit()
    }

    /// One of two bills that are the same payment stops; paid history of both stays. When the one
    /// going was the loan's, the one kept takes over the link, so the loan still knows its bill.
    func keepBill(_ keepId: UUID, stopping otherId: UUID) throws {
        guard let keep = fetch(PlannedItemRecord.self, #Predicate { $0.id == keepId }).first,
              let other = fetch(PlannedItemRecord.self, #Predicate { $0.id == otherId }).first else { throw StoreError.notFound }
        if keep.debtId == nil, let debtId = other.debtId { keep.debtId = debtId }
        archive(other)
        context.insert(AuditRecord(action: "bill.duplicate", subjectId: otherId, summary: "Kept \(keep.name), stopped \(other.name)"))
        try commit()
    }

    private func archive(_ record: PlannedItemRecord) {
        let id = record.id
        record.archived = true
        record.updatedAt = now()
        // Future unpaid occurrences were only projections; paid ones stay as history
        for occ in fetch(OccurrenceRecord.self, #Predicate { $0.itemId == id })
        where occ.paidMinor == 0 && !occ.skipped && occ.dueDate >= calendar.startOfDay(for: now()) {
            context.delete(occ)
        }
    }

    /// Records a real payment for an occurrence and links them
    @discardableResult
    func pay(occurrenceId: UUID, amount: Money, accountId: UUID, categoryId: UUID?, date: Date, key: UUID) throws -> UUID {
        guard let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occurrenceId }).first,
              let item = plannedItem(occ.itemId),
              let account = account(accountId) else { throw StoreError.notFound }
        // A retry of the same save returns the payment already made
        if let existing = fetch(EntryRecord.self, #Predicate { $0.idempotencyKey == key }).first, existing.status == .posted {
            return existing.id
        }
        try checkNotOverpaying(occ.occurrence, item: item, by: amount)
        if let debtId = item.debtId, item.direction == .outflow {
            guard let debt = self.account(debtId) else { throw StoreError.notFound }
            let split = DebtCalculator.split(payment: amount, owed: snapshot.balance(debtId).negated,
                                             annualRateBps: debt.debtRateBps ?? 0)
            return try payDebt(debtId, from: accountId, amount: amount, interest: split.interest, fees: .zero(amount.currency),
                               date: date, key: key, occurrenceId: occurrenceId)
        }
        let entry: Entry
        do {
            if item.direction == .inflow {
                guard let category = (categoryId ?? item.categoryId).flatMap(self.account) ?? defaultIncomeCategory else {
                    throw StoreError.invalid("Choose an income category.")
                }
                entry = try EntryFactory.income(amount, to: account.info, category: category.info, date: date,
                                                memo: item.name, key: key, occurrenceId: occurrenceId)
            } else {
                guard let category = (categoryId ?? item.categoryId).flatMap(self.account) else {
                    throw StoreError.invalid("Choose a spending category.")
                }
                entry = try EntryFactory.expense(amount, from: account.info, category: category.info, date: date,
                                                 memo: item.name, key: key, occurrenceId: occurrenceId)
            }
        } catch { throw StoreError.from(error) }
        return try post(entry)
    }

    /// Links an entry that is already posted (e.g. from the bank) to an occurrence
    func match(occurrenceId: UUID, entryId: UUID) throws {
        guard let record = entryRecord(entryId), record.status == .posted else { throw StoreError.notFound }
        guard record.occurrenceId != occurrenceId else { return }
        guard let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occurrenceId }).first,
              let item = plannedItem(occ.itemId) else { throw StoreError.notFound }
        try checkNotOverpaying(occ.occurrence, item: item, by: paymentAmount(of: record.entry, direction: item.direction))
        if let previous = record.occurrenceId { removePayment(of: record.entry, from: previous) }
        record.occurrenceId = occurrenceId
        record.updatedAt = now()
        applyPayment(of: record.entry, to: occurrenceId)
        try commit()
    }

    /// Takes a payment off its bill. The entry stays exactly as it was; the bill reopens.
    func unlink(entryId: UUID) throws {
        guard let record = entryRecord(entryId), let occ = record.occurrenceId else { throw StoreError.notFound }
        if record.status == .posted { removePayment(of: record.entry, from: occ) }
        record.occurrenceId = nil
        // Unlinked on purpose: don't suggest the same bill straight back
        record.dismissedOccurrenceIds.append(occ)
        record.updatedAt = now()
        try commit()
    }

    /// "Not a bill": this entry won't be suggested for that bill again
    func dismissBillMatch(entryId: UUID, occurrenceId: UUID) throws {
        guard let record = entryRecord(entryId) else { throw StoreError.notFound }
        guard !record.dismissedOccurrenceIds.contains(occurrenceId) else { return }
        record.dismissedOccurrenceIds.append(occurrenceId)
        try commit()
    }

    func skip(occurrenceId: UUID) throws {
        try setSkipped(true, occurrenceId: occurrenceId)
    }

    func unskip(occurrenceId: UUID) throws {
        try setSkipped(false, occurrenceId: occurrenceId)
    }

    private func setSkipped(_ skipped: Bool, occurrenceId: UUID) throws {
        guard let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occurrenceId }).first else { throw StoreError.notFound }
        var o = occ.occurrence
        o.skipped = skipped
        occ.update(from: o)
        try commit()
    }

    /// Money out can't settle more than is left on a bill. Estimates settle at
    /// whatever was really paid, income can arrive larger than expected, and
    /// paying more than a card or loan's monthly amount is an extra repayment.
    private func checkNotOverpaying(_ occ: Occurrence, item: PlannedItem, by amount: Money) throws {
        guard item.direction == .outflow, item.debtId == nil, !occ.isEstimate, amount > occ.remaining else { return }
        if occ.remaining.isZero {
            throw StoreError.invalid("\(item.name) is already paid. Unlink the earlier payment first if it was wrong.")
        }
        throw StoreError.invalid("That's more than the \(occ.remaining.formatted) left on \(item.name).")
    }

    /// Keeps occurrences generated through the horizon; call on launch and when a month starts
    func extendSchedules() {
        for record in fetch(PlannedItemRecord.self) where !record.archived {
            regenerateOccurrences(for: record.item)
        }
        try? commit()
    }

    private func plannedItem(_ id: UUID) -> PlannedItem? {
        fetch(PlannedItemRecord.self, #Predicate { $0.id == id }).first?.item
    }

    private var defaultIncomeCategory: LedgerAccountRecord? {
        fetch(LedgerAccountRecord.self).filter { $0.kind == .income && !$0.archived }.sorted { $0.sortOrder < $1.sortOrder }.first
    }

    private func regenerateOccurrences(for item: PlannedItem) {
        let itemId = item.id
        let records = fetch(OccurrenceRecord.self, #Predicate { $0.itemId == itemId })
        let today = calendar.startOfDay(for: now())
        guard let through = calendar.date(byAdding: .day, value: Self.horizonDays, to: today) else { return }
        // Only today onwards follows the schedule. Earlier occurrences (paid, or
        // unpaid and therefore overdue) are history, and a new bill never invents
        // past payments the person has probably already made.
        let rebuilt = OccurrencePlanner.regenerate(item, existing: records.map(\.occurrence),
                                                   from: today, through: through, calendar: calendar)
        let keep = Set(rebuilt.map(\.id))
        for r in records where !keep.contains(r.id) { context.delete(r) }
        for o in rebuilt {
            if let r = records.first(where: { $0.id == o.id }) { r.update(from: o) } else { context.insert(OccurrenceRecord(o)) }
        }
    }

    private func paymentAmount(of entry: Entry, direction: Direction) -> Money {
        let sheet = entry.lines.filter { account($0.accountId)?.kind.isBalanceSheet == true }.map(\.amount)
        let c = entry.lines.first?.amount.currency ?? currency
        return direction == .outflow
            ? sheet.filter(\.isNegative).sum(c).negated
            : sheet.filter(\.isPositive).sum(c)
    }

    private func applyPayment(of entry: Entry, to occurrenceId: UUID) {
        guard let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occurrenceId }).first,
              let item = plannedItem(occ.itemId) else { return }
        var o = occ.occurrence
        o.recordPayment(entryId: entry.id, amount: paymentAmount(of: entry, direction: item.direction))
        occ.update(from: o)
    }

    private func removePayment(of entry: Entry, from occurrenceId: UUID) {
        guard let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occurrenceId }).first,
              let item = plannedItem(occ.itemId) else { return }
        var o = occ.occurrence
        o.removePayment(entryId: entry.id, amount: paymentAmount(of: entry, direction: item.direction))
        occ.update(from: o)
    }

    // MARK: - Debts

    /// Where interest and fees are recorded as spending; recreated if it was removed
    var interestCategory: LedgerAccountRecord {
        systemCategory("interest", name: "Interest & fees", colorHex: "#8E8E93", icon: "percent", group: "Other", sortOrder: 99)
    }

    /// Where loan instalments are budgeted unless a loan names its own category:
    /// the whole payment, interest and repayment together
    var loanCategory: LedgerAccountRecord {
        systemCategory("loanPayments", name: "Loan payments", colorHex: "#5E5CE6", icon: "building.columns", group: "Bills", sortOrder: 98)
    }

    /// A loan is paid from its own category (Loan payments unless it names another);
    /// card interest and fees stay in Interest & fees
    func chargeCategory(for debt: LedgerAccountRecord) -> LedgerAccountRecord {
        guard debt.kind == .loan else { return interestCategory }
        if let id = debt.debtCategoryId, let chosen = account(id), chosen.kind == .expense, !chosen.archived { return chosen }
        return loanCategory
    }

    /// Found by its role, so a renamed one is still found; older stores are matched by name once
    private func systemCategory(_ role: String, name: String, colorHex: String, icon: String, group: String, sortOrder: Int,
                                kind: AccountKind = .expense) -> LedgerAccountRecord {
        let raw = kind.rawValue
        let expenses = fetch(LedgerAccountRecord.self, #Predicate { $0.kindRaw == raw })
        if let existing = expenses.first(where: { $0.systemRole == role })
            ?? expenses.first(where: { $0.systemRole == nil && $0.name == name }) {
            if existing.archived { existing.archived = false }
            existing.systemRole = role
            return existing
        }
        let record = LedgerAccountRecord(name: name, kind: kind, currency: currency, colorHex: colorHex,
                                         icon: icon, group: group, sortOrder: sortOrder)
        record.systemRole = role
        context.insert(record)
        // A snapshot built before it was added doesn't know it
        revision += 1
        return record
    }

    /// Puts a loan's payments in a spending category (nil for Loan payments). Several loans can share one;
    /// the payments already made move with it, and the month's plan follows.
    func setLoanCategory(_ categoryId: UUID?, for loanId: UUID) throws {
        guard let loan = account(loanId), loan.kind == .loan else { throw StoreError.notFound }
        if let categoryId {
            guard let category = account(categoryId), category.kind == .expense, !category.archived else { throw StoreError.notFound }
        }
        let before = chargeCategory(for: loan)
        loan.debtCategoryId = categoryId == loanCategory.id ? nil : categoryId
        loan.updatedAt = now()
        let after = chargeCategory(for: loan)
        guard before.id != after.id else { try commit(); return }
        context.insert(AuditRecord(action: "debt.category", subjectId: loanId, summary: "\(loan.name): payments under \(after.name)"))
        try commit()
        let movedMonths = try moveLoanPayments()
        // Not paid yet this month: its instalment is no longer planned where it was, so free it there
        if let monthly = loan.debtTerms?.monthlyPayment, !movedMonths.contains(snapshot.monthKey) {
            let month = snapshot.monthKey
            let planned = snapshot.budget.allocated(before.id, month: month)
            let unspent = Money.max(planned - snapshot.budget.spent(before.id, month: month), .zero(currency))
            let take = Money.min(monthly, unspent)
            if take.isPositive { try setAllocation(planned - take, categoryId: before.id, month: month) }
        }
        try planInstalments(for: snapshot.monthKey, category: after)
    }

    /// Loans whose payments count under a category
    func loans(in categoryId: UUID) -> [LedgerAccountRecord] {
        fetch(LedgerAccountRecord.self).filter { $0.kind == .loan && !$0.archived && chargeCategory(for: $0).id == categoryId }
    }

    /// Saves a card's or loan's rate and monthly payment, or clears them with nil.
    /// With an account to pay from and a due day, the payment is kept as a monthly
    /// bill, so it's reserved in safe-to-spend and shows in Plan.
    func saveDebtTerms(_ terms: DebtTerms?, for debtId: UUID, paidFrom fundingId: UUID?) throws {
        guard let debt = account(debtId), debt.kind.isLiability else { throw StoreError.notFound }
        if let terms {
            guard terms.monthlyPayment.isPositive else { throw StoreError.invalid("Enter the monthly payment.") }
            guard (0...10_000).contains(terms.annualRateBps) else { throw StoreError.invalid("Enter the yearly rate as a percentage, e.g. 4.5.") }
            if let day = terms.dueDay, !(1...31).contains(day) { throw StoreError.invalid("Choose a due day from 1 to 31.") }
        }
        debt.debtTerms = terms
        debt.updatedAt = now()

        var linked = fetch(PlannedItemRecord.self).filter { $0.debtId == debtId && !$0.archived }
        if let terms, let fundingId, let dueDay = terms.dueDay {
            // A bill already kept by hand for this payment becomes the loan's, rather than a second one
            if linked.isEmpty, debt.kind == .loan,
               let same = sameLoanBill(terms.monthlyPayment, category: snapshot.loanCategories[debtId], linkedToo: false) {
                linked = [same]
            }
            let start = DebtCalculator.nextDueDate(dueDay: dueDay, onOrAfter: now(), calendar: calendar)
            let item = PlannedItem(id: linked.first?.id ?? UUID(), name: "\(debt.name) payment", direction: .outflow,
                                   amount: terms.monthlyPayment,
                                   schedule: Schedule(start: start, frequency: .monthly(every: 1)),
                                   accountId: fundingId, debtId: debtId)
            if let record = linked.first { record.update(from: item) } else { context.insert(PlannedItemRecord(item)) }
            for extra in linked.dropFirst() { archive(extra) }
            regenerateOccurrences(for: item)
        } else {
            for record in linked { archive(record) }
        }
        context.insert(AuditRecord(action: "debt.terms", subjectId: debtId,
                                   summary: terms.map { "\(debt.name): \($0.annualRatePercent)% a year, \(MoneyFormat.string($0.monthlyPayment)) a month" }
                                       ?? "\(debt.name): terms removed"))
        try commit()
        try splitEarlierPayments(debtId)
    }

    /// Records a card or loan payment: the paying account drops by the whole amount,
    /// the debt by the principal, and interest and fees count as spending.
    @discardableResult
    func payDebt(_ debtId: UUID, from fundingId: UUID, amount: Money, interest: Money, fees: Money,
                 date: Date, key: UUID, occurrenceId: UUID? = nil) throws -> UUID {
        guard let debt = account(debtId), let funding = account(fundingId) else { throw StoreError.notFound }
        // A retry of a payment already saved returns it, before any check that its own effect would now fail
        if let saved = postedEntry(key: key) { return saved }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        guard !interest.isNegative, !fees.isNegative else { throw StoreError.invalid("Interest and fees can't be negative.") }
        guard !(amount < interest + fees) else { throw StoreError.invalid("Interest and fees can't be more than the payment.") }
        let principal = amount - interest - fees
        let owed = snapshot.balance(debtId).negated
        if owed < principal {
            throw StoreError.invalid("That's more than the \(MoneyFormat.string(Money.max(owed, .zero(owed.currency)))) you owe. Lower the payment or the principal.")
        }
        let entry: Entry
        do {
            entry = try EntryFactory.debtPayment(principal: principal, interest: interest, fees: fees,
                                                 from: funding.info, debt: debt.info, interestCategory: chargeCategory(for: debt).info,
                                                 date: date, memo: "\(debt.name) payment", key: key, occurrenceId: occurrenceId)
        } catch { throw StoreError.from(error) }
        let id = try post(entry)
        try tagDebtPayment(id, debt: debt.id, fees: fees)
        try planInstalments(for: BudgetMonth.key(for: date, calendar: snapshot.calendar), category: chargeCategory(for: debt))
        return id
    }

    /// Instalments are money that was always going to go, so they're planned on their own: a budget line
    /// is raised to cover what's been paid from it and the monthly instalment of every loan that belongs to it.
    private func planInstalments(for month: String, category: LedgerAccountRecord) throws {
        var needed = snapshot.budget.spent(category.id, month: month)
        let monthly = loans(in: category.id).compactMap { $0.debtTerms?.monthlyPayment }.sum(currency)
        needed = Money.max(needed, monthly)
        let line = snapshot.budget.line(category.id, month: month)
        let shortfall = needed - line.allocated - line.carriedIn
        guard shortfall.isPositive else { return }
        try setAllocation(line.allocated + shortfall, categoryId: category.id, month: month)
    }

    /// Moves loan payments recorded under another category (older ones under Interest & fees, or a loan
    /// that changed category) to their loan's category, then plans this month's instalments. Safe to run on every launch.
    func tidyLoanPayments() throws {
        let loans = fetch(LedgerAccountRecord.self).filter { $0.kind == .loan && !$0.archived }
        guard !loans.isEmpty else { return }
        try moveLoanPayments()
        for loan in loans { try splitEarlierPayments(loan.id) }
        var planned = Set<UUID>()
        for loan in loans {
            let category = chargeCategory(for: loan)
            if planned.insert(category.id).inserted { try planInstalments(for: snapshot.monthKey, category: category) }
        }
    }

    /// Re-records each loan payment whose charge sits in a category other than its loan's, and moves
    /// what was planned for it there too. Returns the months moved.
    @discardableResult
    private func moveLoanPayments() throws -> Set<String> {
        struct Move: Hashable { let from: UUID, to: UUID, month: String }
        var moved: [Move: Money] = [:]
        for record in fetch(EntryRecord.self) where record.status == .posted && record.kind == .debtPayment {
            guard let parts = debtPaymentParts(record), parts.debt.kind == .loan,
                  let current = record.entry.lines.first(where: { account($0.accountId)?.kind == .expense })?.accountId else { continue }
            let target = chargeCategory(for: parts.debt)
            guard current != target.id else { continue }
            let entry = try EntryFactory.debtPayment(principal: parts.principal, interest: parts.interest, fees: parts.fees,
                                                     from: parts.funding.info, debt: parts.debt.info, interestCategory: target.info,
                                                     date: record.date, memo: record.memo, key: UUID(), occurrenceId: record.occurrenceId)
            try tagDebtPayment(try replace(record.id, with: entry, notes: record.notes), debt: parts.debt.id, fees: parts.fees)
            let move = Move(from: current, to: target.id, month: BudgetMonth.key(for: record.date, calendar: calendar))
            moved[move] = (moved[move] ?? .zero(currency)) + parts.total
        }
        // What was planned for those payments goes with them
        for (move, amount) in moved {
            let planned = snapshot.budget.allocated(move.from, month: move.month)
            let take = Money.min(amount, planned)
            guard take.isPositive else { continue }
            try setAllocation(planned - take, categoryId: move.from, month: move.month)
            try setAllocation(snapshot.budget.allocated(move.to, month: move.month) + take, categoryId: move.to, month: move.month)
        }
        return Set(moved.keys.map(\.month))
    }

    /// Links income that arrived some other way (a statement import, a typed entry) to the expected
    /// payment it settles, so a salary already in the bank isn't still waited for, or recorded twice.
    /// Matches on the plan's income category, within 10 days of the due date. Safe to run on every launch.
    func linkExpectedIncome() throws {
        let items = fetch(PlannedItemRecord.self).filter { !$0.archived }.map(\.item).filter { $0.direction == .inflow }
        guard !items.isEmpty else { return }
        let occurrences = fetch(OccurrenceRecord.self)
        let linked = Set(occurrences.flatMap { $0.occurrence.paidEntryIds })
        var open = occurrences.filter { record in
            let o = record.occurrence
            return !o.skipped && o.paidEntryIds.isEmpty && items.contains { $0.id == o.itemId }
        }
        let window: TimeInterval = 10 * 86_400
        let unlinked = fetch(EntryRecord.self).filter {
            $0.status == .posted && $0.kind == .income && $0.occurrenceId == nil && !linked.contains($0.id)
        }.sorted { $0.date < $1.date }
        var changed = false
        for record in unlinked {
            let entry = record.entry
            let candidates = open.filter { occ in
                guard let item = items.first(where: { $0.id == occ.itemId }),
                      abs(occ.dueDate.timeIntervalSince(record.date)) <= window else { return false }
                if let category = item.categoryId, entry.lines.contains(where: { $0.accountId == category }) { return true }
                // A bank message that didn't say it was pay ("Other income"): the exact amount into the account it's paid to
                guard let account = item.accountId else { return false }
                return entry.lines.contains { $0.accountId == account && $0.amount == item.amount }
            }
            guard let best = candidates.min(by: { abs($0.dueDate.timeIntervalSince(record.date)) < abs($1.dueDate.timeIntervalSince(record.date)) })
            else { continue }
            record.occurrenceId = best.id
            record.updatedAt = now()
            applyPayment(of: entry, to: best.id)
            open.removeAll { $0.id == best.id }
            changed = true
        }
        if changed { try commit() }
    }

    /// Income of exactly this amount already in this account within 10 days, not settling anything expected:
    /// pay a bank message saved before the person said it arrived
    func unlinkedIncome(_ amount: Money, into accountId: UUID, near date: Date) -> EntryRecord? {
        let window: TimeInterval = 10 * 86_400
        let from = date.addingTimeInterval(-window), to = date.addingTimeInterval(window)
        let kind = EntryKind.income.rawValue
        let paying = Set(fetch(OccurrenceRecord.self).flatMap { $0.occurrence.paidEntryIds })
        return fetch(EntryRecord.self, #Predicate { $0.kindRaw == kind && $0.date >= from && $0.date <= to })
            .filter { r in
                r.status == .posted && r.occurrenceId == nil && !paying.contains(r.id)
                    && r.lines.contains { $0.accountId == accountId && $0.minorUnits == amount.minorUnits && $0.currency == amount.currency }
            }
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// The parts of a recorded card or loan payment
    struct DebtPaymentParts {
        let debt: LedgerAccountRecord
        let funding: LedgerAccountRecord
        let total: Money
        let principal: Money
        let interest: Money
        let fees: Money
    }

    func debtPaymentParts(_ record: EntryRecord) -> DebtPaymentParts? {
        guard record.kind == .debtPayment else { return nil }
        let entry = record.entry
        guard let fundingLine = entry.lines.first(where: { account($0.accountId)?.kind.isAsset == true }),
              let funding = account(fundingLine.accountId) else { return nil }
        let zero = Money.zero(fundingLine.amount.currency)
        // An interest-only payment has no line on the debt; the entry remembers which one it paid
        let debtLine = entry.lines.first { account($0.accountId)?.kind.isLiability == true }
        guard let debt = (debtLine?.accountId ?? record.debtId).flatMap(account), debt.kind.isLiability else { return nil }
        let charges = entry.lines.filter { account($0.accountId)?.kind == .expense }.map(\.amount)
        let interest: Money, fees: Money
        if let saved = record.debtFeesMinor {
            fees = Money(minorUnits: saved, currency: zero.currency)
            interest = charges.sum(zero.currency) - fees
        } else {
            // Saved before the split was kept: lines have no order, so the larger charge is taken as interest
            let sorted = charges.sorted { $0.minorUnits > $1.minorUnits }
            interest = sorted.first ?? zero
            fees = sorted.dropFirst().sum(zero.currency)
        }
        return DebtPaymentParts(debt: debt, funding: funding, total: fundingLine.amount.negated, principal: debtLine?.amount ?? zero,
                                interest: interest, fees: fees)
    }

    /// Remembers which debt a payment was for and how much of it was fees
    private func tagDebtPayment(_ id: UUID, debt: UUID, fees: Money) throws {
        guard let record = entryRecord(id) else { return }
        record.debtId = debt
        record.debtFeesMinor = fees.minorUnits
        try context.save()
    }

    /// Corrects a payment recorded with the wrong amount, account or date. The original is
    /// replaced, not changed, so the history shows both.
    @discardableResult
    func editDebtPayment(_ entryId: UUID, from fundingId: UUID, amount: Money, interest: Money, fees: Money,
                         date: Date) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted, let parts = debtPaymentParts(record),
              let funding = account(fundingId) else { throw StoreError.notFound }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        guard !interest.isNegative, !fees.isNegative else { throw StoreError.invalid("Interest and fees can't be negative.") }
        guard !(amount < interest + fees) else { throw StoreError.invalid("Interest and fees can't be more than the payment.") }
        let principal = amount - interest - fees
        let owedBefore = snapshot.balance(parts.debt.id).negated + parts.principal
        if owedBefore < principal {
            throw StoreError.invalid("That's more than the \(MoneyFormat.string(Money.max(owedBefore, .zero(owedBefore.currency)))) you owed. Lower the payment or the principal.")
        }
        let oldMonth = BudgetMonth.key(for: record.date, calendar: snapshot.calendar)
        let entry: Entry
        do {
            entry = try EntryFactory.debtPayment(principal: principal, interest: interest, fees: fees,
                                                 from: funding.info, debt: parts.debt.info,
                                                 interestCategory: chargeCategory(for: parts.debt).info, date: date,
                                                 memo: record.memo, key: UUID(), occurrenceId: record.occurrenceId)
        } catch { throw StoreError.from(error) }
        let id = try replace(entryId, with: entry, notes: record.notes)
        try tagDebtPayment(id, debt: parts.debt.id, fees: fees)
        let category = chargeCategory(for: parts.debt)
        let newMonth = BudgetMonth.key(for: date, calendar: snapshot.calendar)
        try planInstalments(for: newMonth, category: category)
        if oldMonth != newMonth { try planInstalments(for: oldMonth, category: category) }
        return id
    }

    /// The entry that set an account's balance when it was added
    func openingEntry(for accountId: UUID) -> EntryRecord? {
        snapshot.entryRecords.first { record in
            record.kind == .openingBalance && record.status == .posted && record.lines.contains { $0.accountId == accountId }
        }
    }

    /// Fixes the balance an account was added with, e.g. a loan entered as 36,000 that was really 63,000.
    /// Everything recorded since stays as it is, so today's balance moves by the same difference.
    func correctOpeningBalance(_ accountId: UUID, to balance: Money) throws {
        try setOpening(accountId, to: balance)
        // A loan started from a statement is finished once something is owed on it
        if settings.unfinishedLoans.contains(accountId), snapshot.balance(accountId).isNegative {
            try updateSettings { $0.unfinishedLoans.removeAll { $0 == accountId } }
        }
        try splitEarlierPayments(accountId)
    }

    private func setOpening(_ accountId: UUID, to balance: Money) throws {
        guard let record = account(accountId) else { throw StoreError.notFound }
        let current = snapshot.balance(accountId)
        if let opening = openingEntry(for: accountId) {
            let old = opening.entry.amount(on: accountId) ?? .zero(balance.currency)
            guard balance != old else { return }
            if record.kind.isLiability && (current - old + balance).isPositive {
                throw StoreError.invalid("Payments since then already add up to more than that. Check the amount, or delete a payment that was saved twice.")
            }
            if balance.isZero { try void(opening.id, reason: "Opening balance corrected to zero"); return }
            let entry: Entry
            do { entry = try EntryFactory.openingBalance(balance, for: record.info, equity: equityAccount.info, date: opening.date) }
            catch { throw StoreError.from(error) }
            try replace(opening.id, with: entry, notes: opening.notes)
        } else {
            guard !balance.isZero else { return }
            if record.kind.isLiability && (current + balance).isPositive {
                throw StoreError.invalid("Payments since then already add up to more than that.")
            }
            let date = snapshot.entries(touching: accountId).map(\.date).min() ?? now()
            let entry: Entry
            do { entry = try EntryFactory.openingBalance(balance, for: record.info, equity: equityAccount.info, date: date) }
            catch { throw StoreError.from(error) }
            _ = try post(entry)
        }
    }

    // MARK: - Statement findings

    /// Keeps what a statement suggested for Home to ask about, leaving out ones already turned down
    func saveFindings(_ findings: [StatementFinding]) throws {
        let dismissed = Set(settings.dismissedFindings)
        var all = (settings.statementFindingsData.flatMap { try? JSONDecoder().decode([StatementFinding].self, from: $0) }) ?? []
        for f in findings where !dismissed.contains(f.id) {
            all.removeAll { $0.kind == f.kind && $0.name == f.name }
            all.append(f)
        }
        let data = try? JSONEncoder().encode(all)
        try updateSettings { $0.statementFindingsData = data }
    }

    /// "Not this": stops asking about it
    func dismissFinding(_ finding: StatementFinding) throws {
        var all = (settings.statementFindingsData.flatMap { try? JSONDecoder().decode([StatementFinding].self, from: $0) }) ?? []
        all.removeAll { $0.id == finding.id }
        let data = try? JSONEncoder().encode(all)
        try updateSettings { $0.statementFindingsData = data; $0.dismissedFindings.append(finding.id) }
    }

    // MARK: - Clearing Home's to do

    /// What clearing changed, so Undo can put it back exactly
    struct ClearedTasks {
        let dismissedBefore: [String]
        let findingsBefore: Data?
    }

    /// Stops showing these on Home until their situation changes. A statement's suggestion is
    /// turned down as "Not this" did, so a rescan doesn't bring it back.
    @discardableResult
    func clearTasks(_ tasks: [HomeTask]) throws -> ClearedTasks {
        let snapshot = self.snapshot
        let before = ClearedTasks(dismissedBefore: settings.dismissedFindings, findingsBefore: settings.statementFindingsData)
        let findingIds = Set(tasks.compactMap { if case .finding(let f) = $0 { f.id } else { nil } })
        var findings = (settings.statementFindingsData.flatMap { try? JSONDecoder().decode([StatementFinding].self, from: $0) }) ?? []
        findings.removeAll { findingIds.contains($0.id) }
        let data = findingIds.isEmpty ? settings.statementFindingsData : try? JSONEncoder().encode(findings)
        let keys = tasks.map { if case .finding(let f) = $0 { f.id } else { $0.clearKey(snapshot) } }
        try updateSettings { s in
            s.statementFindingsData = data
            for key in keys where !s.dismissedFindings.contains(key) { s.dismissedFindings.append(key) }
        }
        return before
    }

    func undoClear(_ cleared: ClearedTasks) throws {
        try updateSettings { $0.dismissedFindings = cleared.dismissedBefore; $0.statementFindingsData = cleared.findingsBefore }
    }

    /// "Yes": pay becomes the salary plan, a loan or bill a monthly bill, all from the account it was seen in
    func acceptFinding(_ finding: StatementFinding, accountId: UUID?) throws {
        switch finding.kind {
        case .pay:
            try setUpSalary(finding.amount, every: .monthly(every: 1), nextPayday: finding.nextDate)
        case .loan where sameLoanBill(finding.amount, category: loanCategory.id) != nil:
            // Already kept, by hand or with the loan: a second bill would hold the money back twice
            break
        case .loan, .bill:
            let item = PlannedItem(name: finding.kind == .loan ? "Loan payment" : finding.name, direction: .outflow,
                                   amount: finding.amount,
                                   schedule: Schedule(start: snapshot.calendar.startOfDay(for: finding.nextDate), frequency: .monthly(every: 1)),
                                   accountId: accountId,
                                   categoryId: finding.kind == .loan ? loanCategory.id : nil)
            try savePlannedItem(item)
        }
        try dismissFinding(finding)
    }

    /// A monthly bill of this amount for a loan payment kept under the loan's category, and with
    /// `linkedToo`, one already linked to a loan paid from that category
    private func sameLoanBill(_ amount: Money, category: UUID?, linkedToo: Bool = true) -> PlannedItemRecord? {
        let loans = Set(snapshot.accountRecords.filter { $0.kind == .loan }.map(\.id))
        return fetch(PlannedItemRecord.self).first { record in
            let item = record.item
            guard !record.archived, item.direction == .outflow, item.amount == amount,
                  item.schedule.frequency == .monthly(every: 1) else { return false }
            if let debtId = item.debtId { return linkedToo && loans.contains(debtId) && category != nil && snapshot.loanCategories[debtId] == category }
            return category != nil && item.categoryId == category
        }
    }

    /// Puts away an account that was started but never used, e.g. setup made one for a statement
    /// and the person went back: nothing in it but a starting balance of nothing. Anything else stays.
    func discardUnusedAccount(_ accountId: UUID) throws {
        guard let record = account(accountId), !record.archived else { return }
        let entries = snapshot.entries(touching: accountId).filter { $0.status == .posted }
        let unused = entries.allSatisfy { $0.kind == .openingBalance && ($0.entry.amount(on: accountId)?.isZero ?? true) }
        guard unused else { return }
        record.archived = true
        record.updatedAt = now()
        try commit()
    }

    // MARK: - Loans from a statement

    /// A loan a statement pays that the app doesn't know yet. It stays at nothing owed, never
    /// below, until the person says what's left; Home asks for that
    @discardableResult
    func addUnfinishedLoan(name: String, openingDate: Date) throws -> LedgerAccountRecord {
        let record = try addAccount(name: name, kind: .loan, balance: .zero(currency), openingDate: openingDate)
        try updateSettings { $0.unfinishedLoans.append(record.id) }
        return record
    }

    /// After an import: the payments it recorded leave the new loan at nothing owed, and the
    /// latest one becomes its monthly payment and bill, on the same day from the same account
    func startLoan(_ loanId: UUID, payments: [(date: Date, amount: Money)], paidFrom fundingId: UUID) throws {
        guard let latest = payments.max(by: { $0.date < $1.date }) else { return }
        try correctOpeningBalance(loanId, to: payments.map(\.amount).sum(currency).negated)
        try saveDebtTerms(DebtTerms(annualRateBps: 0, monthlyPayment: latest.amount,
                                    dueDay: snapshot.calendar.component(.day, from: latest.date)),
                          for: loanId, paidFrom: fundingId)
    }

    /// A loan from a statement that nothing has been recorded on yet: saying "This is not a loan"
    /// can take it away without changing any money
    func canDropUnfinishedLoan(_ loanId: UUID) -> Bool {
        guard settings.unfinishedLoans.contains(loanId), account(loanId)?.kind == .loan else { return false }
        return snapshot.entries(touching: loanId).filter { $0.status == .posted }
            .allSatisfy { $0.kind == .openingBalance && ($0.entry.amount(on: loanId)?.isZero ?? true) }
    }

    /// "This is not a loan": its payment bill goes, it leaves Home's questions, and the empty account is put away
    func dropUnfinishedLoan(_ loanId: UUID) throws {
        guard canDropUnfinishedLoan(loanId), let loan = account(loanId) else {
            throw StoreError.invalid("Payments are already saved on it. Change its type instead.")
        }
        if loan.debtTerms != nil { try saveDebtTerms(nil, for: loanId, paidFrom: nil) }
        try updateSettings { $0.unfinishedLoans.removeAll { $0 == loanId } }
        try discardUnusedAccount(loanId)
    }

    /// "It's a loan": a statement's loan payment starts a loan to finish from Home, with its bill
    func acceptFindingAsLoan(_ finding: StatementFinding, accountId: UUID?) throws {
        let loan = try addUnfinishedLoan(name: "Loan", openingDate: now())
        try saveDebtTerms(DebtTerms(annualRateBps: 0, monthlyPayment: finding.amount,
                                    dueDay: snapshot.calendar.component(.day, from: finding.nextDate)),
                          for: loan.id, paidFrom: accountId)
        try dismissFinding(finding)
    }

    /// What's left on a loan started from a statement, a new name when given, and its rate when known.
    /// Payments already recorded stay; the start moves so today's amount owed is what they typed,
    /// after each of those payments has had its month's interest taken out
    func finishLoan(_ loanId: UUID, name: String, owed: Money, annualRateBps: Int?) throws {
        guard let loan = account(loanId), loan.kind == .loan else { throw StoreError.notFound }
        let title = name.trimmingCharacters(in: .whitespaces)
        guard owed.isPositive else { throw StoreError.invalid("Enter what you still owe.") }
        let rate = loan.debtTerms == nil ? 0 : annualRateBps ?? loan.debtTerms?.annualRateBps ?? 0
        let opening = openingEntry(for: loanId)?.entry.amount(on: loanId)?.negated ?? .zero(currency)
        // Interest makes the start a little more than owed plus payments; a few rounds settle it to the cent
        var start = opening + owed + snapshot.balance(loanId)
        for _ in 0..<10 {
            let after = paymentSplits(loanId, opening: start, rateBps: rate).owed
            if after == owed { break }
            start += owed - after
        }
        try correctOpeningBalance(loanId, to: start.negated)
        if !title.isEmpty { loan.name = title }
        loan.updatedAt = now()
        // Saved again so the bill takes the new name, and the rate when given
        if var terms = loan.debtTerms {
            if let annualRateBps { terms.annualRateBps = annualRateBps }
            try saveDebtTerms(terms, for: loanId, paidFrom: snapshot.paymentItem(for: loanId)?.accountId)
        }
        try updateSettings { $0.unfinishedLoans.removeAll { $0 == loanId } }
        // The person said 0%: the instalments already recorded are loan payments too, counted in full
        if annualRateBps == 0 { try splitEarlierPayments(loanId, confirmedZero: true) }
    }

    /// Instalments recorded before what's owed on a loan was known went in whole, as plain
    /// transfers. Once what's owed and the rate are known, each is recorded again as a loan
    /// payment, in date order: a month's interest on what was owed then, the rest off the loan.
    /// Only transfers of the monthly payment are taken, so a lump sum paid in stays as it was.
    private func splitEarlierPayments(_ loanId: UUID, confirmedZero: Bool = false) throws {
        // Elsewhere 0% can mean the rate isn't known yet, so it only splits at 0% when the person confirmed it
        guard let loan = account(loanId), loan.kind == .loan, let rate = loan.debtTerms?.annualRateBps,
              rate > 0 || (rate == 0 && confirmedZero),
              let opening = openingEntry(for: loanId)?.entry.amount(on: loanId)?.negated, opening.isPositive else { return }
        let splits = paymentSplits(loanId, opening: opening, rateBps: rate).splits
        guard !splits.isEmpty else { return }
        let category = chargeCategory(for: loan)
        var months = Set<String>()
        for (record, funding, split) in splits {
            let entry: Entry
            do {
                entry = try EntryFactory.debtPayment(principal: split.principal, interest: split.interest, fees: split.fees,
                                                     from: funding.info, debt: loan.info, interestCategory: category.info,
                                                     date: record.date, memo: record.memo, key: UUID(), occurrenceId: record.occurrenceId)
            } catch { throw StoreError.from(error) }
            try tagDebtPayment(try replace(record.id, with: entry, notes: record.notes), debt: loan.id, fees: split.fees)
            months.insert(BudgetMonth.key(for: record.date, calendar: snapshot.calendar))
        }
        for month in months { try planInstalments(for: month, category: category) }
    }

    /// Walks a loan's entries from a given start: which instalment transfers would split, and what's owed after
    private func paymentSplits(_ loanId: UUID, opening: Money, rateBps: Int)
        -> (splits: [(record: EntryRecord, funding: LedgerAccountRecord, split: PaymentSplit)], owed: Money) {
        let monthly = account(loanId)?.debtTerms?.monthlyPayment
        let records = snapshot.entryRecords
            .filter { $0.status == .posted && $0.lines.contains { $0.accountId == loanId } }
            .sorted { ($0.date, $0.kind == .openingBalance ? 0 : 1) < ($1.date, $1.kind == .openingBalance ? 0 : 1) }
        var owed = opening
        var splits: [(EntryRecord, LedgerAccountRecord, PaymentSplit)] = []
        for record in records {
            guard record.kind != .openingBalance, let paid = record.entry.amount(on: loanId) else { continue }
            if record.kind == .transfer, paid.isPositive, paid == monthly,
               let funding = record.lines.lazy.compactMap({ self.account($0.accountId) }).first(where: { $0.kind.isAsset }) {
                let split = DebtCalculator.split(payment: paid, owed: owed, annualRateBps: rateBps)
                if split.interest.isPositive || (rateBps == 0 && split.principal.isPositive), !split.overpaid.isPositive {
                    splits.append((record, funding, split))
                    owed -= split.principal
                    continue
                }
            }
            owed -= paid
        }
        return (splits, owed)
    }

    /// Remembers the bank's number for an account, read from its statement
    func setAccountNumber(_ accountId: UUID, _ number: String) throws {
        try setAccountNumber(accountId, typed: number)
    }

    /// A statement reaching back before the balance an account was added with: that balance already
    /// included everything older, so counting those rows on top of it counts them twice. The start
    /// moves back instead: to the statement's own opening balance on its first day when it gives one
    /// and nothing older is recorded, else to the added balance less what's recorded before it.
    /// Returns whether anything changed.
    @discardableResult
    func anchorOpening(_ accountId: UUID, statementOpening: Money?, firstDay: Date) throws -> Bool {
        guard let record = account(accountId) else { throw StoreError.notFound }
        let start = snapshot.calendar.startOfDay(for: firstDay)
        let opening = openingEntry(for: accountId)
        let others = snapshot.entries(touching: accountId).filter { $0.kind != .openingBalance && $0.status == .posted }
        func moved(_ r: EntryRecord) -> Int64 { r.lines.filter { $0.accountId == accountId }.reduce(0) { $0 + $1.minorUnits } }

        let started: Money
        if let opening {
            let older = others.filter { $0.date < opening.date }
            guard let earliest = older.map(\.date).min() else { return false }
            let newBalance: Money
            let newDate: Date
            if let statementOpening, !others.contains(where: { $0.date < start }) {
                newBalance = statementOpening
                newDate = start
            } else {
                let old = opening.entry.amount(on: accountId) ?? .zero(record.currency)
                newBalance = old - Money(minorUnits: older.reduce(0) { $0 + moved($1) }, currency: record.currency)
                newDate = snapshot.calendar.startOfDay(for: earliest)
            }
            if newBalance.isZero {
                try void(opening.id, reason: "Started from a statement")
                return true
            }
            let entry: Entry
            do { entry = try EntryFactory.openingBalance(newBalance, for: record.info, equity: equityAccount.info, date: newDate) }
            catch { throw StoreError.from(error) }
            _ = try replace(opening.id, with: entry, notes: opening.notes)
            started = newBalance
        } else {
            // Added at nothing: the statement's opening is the only start there is
            guard let statementOpening, !statementOpening.isZero, !others.contains(where: { $0.date < start }) else { return false }
            let entry: Entry
            do { entry = try EntryFactory.openingBalance(statementOpening, for: record.info, equity: equityAccount.info, date: start) }
            catch { throw StoreError.from(error) }
            _ = try post(entry)
            started = statementOpening
        }
        context.insert(AuditRecord(action: "account.anchored", subjectId: accountId,
                                   summary: "Started \(record.name) at \(MoneyFormat.string(started)) from a statement"))
        try commit()
        return true
    }

    // MARK: - Wrong account type

    /// Entries on an account that could belong to another one instead: not what it was added with,
    /// not a statement check, and not money moved between the two
    func movableEntries(of accountId: UUID, to targetId: UUID?) -> [EntryRecord] {
        snapshot.entries(touching: accountId).filter { record in
            ![.openingBalance, .reconciliation].contains(record.kind)
                && !record.lines.contains { $0.accountId == targetId }
        }
    }

    /// Fixes an account saved as the wrong type, e.g. a loan added as a bank account. The amount it was
    /// added with keeps its size but moves to the right side (money you have becomes money you owe),
    /// and entries recorded on it by mistake can go to the account they really came from.
    func changeAccountType(_ accountId: UUID, to kind: AccountKind, movingEntriesTo targetId: UUID? = nil) throws {
        guard let record = account(accountId), !record.isSystem else { throw StoreError.notFound }
        guard kind.isBalanceSheet else { throw StoreError.invalid("Choose an account type.") }
        var target: LedgerAccountRecord?
        if let targetId {
            guard targetId != accountId, let t = account(targetId), t.kind.isBalanceSheet, !t.archived else {
                throw StoreError.invalid("Choose another of your accounts to move the items to.")
            }
            target = t
        }
        let moving = target.map { movableEntries(of: accountId, to: $0.id) } ?? []
        guard kind != record.kind || !moving.isEmpty else { return }
        if record.kind.isLiability && !kind.isLiability
            && snapshot.entries(touching: accountId).contains(where: { $0.kind == .debtPayment && !moving.contains($0) }) {
            throw StoreError.invalid("Payments to it are saved as card or loan payments. Delete them first, or move them to another account.")
        }

        let zero = Money.zero(record.currency)
        let opening = openingEntry(for: accountId)
        let oldOpening = opening?.entry.amount(on: accountId) ?? zero
        // What you owe is stored as a negative balance, what you have as a positive one
        let newOpening = kind.isLiability ? oldOpening.magnitude.negated : oldOpening.magnitude
        let moved = moving.compactMap { $0.entry.amount(on: accountId) }.sum(record.currency)
        let after = snapshot.balance(accountId) - moved - oldOpening + newOpening
        if kind.isLiability && after.isPositive {
            throw StoreError.invalid("The money saved coming in is more than it was added with, so it would show nothing owed. Move the items that belong to another account, or correct the amount it was added with.")
        }

        if record.kind.isLiability && !kind.isLiability && record.debtTerms != nil {
            try saveDebtTerms(nil, for: accountId, paidFrom: nil)
        }
        if let opening, newOpening != oldOpening {
            let entry: Entry
            do { entry = try EntryFactory.openingBalance(newOpening, for: record.info, equity: equityAccount.info, date: opening.date) }
            catch { throw StoreError.from(error) }
            _ = try stageReplacement(opening.id, with: entry, notes: opening.notes)
        }
        if let target {
            for old in moving {
                let e = old.entry
                let lines = e.lines.map { Line(accountId: $0.accountId == accountId ? target.id : $0.accountId, amount: $0.amount) }
                let entry = Entry(kind: e.kind, date: e.date, memo: e.memo, lines: lines, occurrenceId: e.occurrenceId)
                _ = try stageReplacement(old.id, with: entry, notes: old.notes)
            }
        }

        let before = AccountStyle.name(for: record.kind)
        if record.colorHex == AccountColors.next(for: record.kind) { record.colorHex = AccountColors.next(for: kind) }
        if record.icon == AccountStyle.icon(for: record.kind) { record.icon = AccountStyle.icon(for: kind) }
        record.kindRaw = kind.rawValue
        record.spendable = kind.defaultSpendable
        record.onBudget = kind.defaultOnBudget
        record.includeInNetWorth = true
        if kind != .loan { record.debtCategoryId = nil }
        record.updatedAt = now()
        if !kind.defaultSpendable, settings.lastUsedAccountId == accountId {
            settings.lastUsedAccountId = target.flatMap { $0.spendable ? $0.id : nil }
                ?? snapshot.accounts.first { $0.spendable && $0.id != accountId }?.id
        }
        var summary = "Changed \(record.name) from \(before) to \(AccountStyle.name(for: kind))"
        if let target, !moving.isEmpty { summary += " and moved \(moving.count) entries to \(target.name)" }
        context.insert(AuditRecord(action: "account.typeChanged", subjectId: accountId, summary: summary))
        try commit()
    }

    /// An expense that was really a card or loan payment (an EMI from a bank statement, say) is
    /// recorded again as one, so it lowers what's owed instead of counting as spending
    @discardableResult
    func recordAsDebtPayment(_ entryId: UUID, debt debtId: UUID, from fundingId: UUID, amount: Money, interest: Money,
                             fees: Money, date: Date, occurrenceId: UUID? = nil) throws -> UUID {
        // Money in counts too: a bank saying it "received" your loan payment was money that left the account
        guard let record = entryRecord(entryId), record.status == .posted,
              record.kind == .expense || record.kind == .income || isMoveBetweenOwnMoney(record),
              let debt = account(debtId), debt.kind.isLiability,
              let funding = account(fundingId), funding.kind.isAsset else { throw StoreError.notFound }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        guard !interest.isNegative, !fees.isNegative else { throw StoreError.invalid("Interest and fees can't be negative.") }
        guard !(amount < interest + fees) else { throw StoreError.invalid("Interest and fees can't be more than the payment.") }
        let principal = amount - interest - fees
        let owed = snapshot.balance(debtId).negated
        if owed < principal {
            throw StoreError.invalid("That's more than the \(MoneyFormat.string(Money.max(owed, .zero(owed.currency)))) you owe. Lower the payment or the principal.")
        }
        let oldMonth = BudgetMonth.key(for: record.date, calendar: snapshot.calendar)
        let entry: Entry
        do {
            entry = try EntryFactory.debtPayment(principal: principal, interest: interest, fees: fees,
                                                 from: funding.info, debt: debt.info, interestCategory: chargeCategory(for: debt).info,
                                                 date: date, memo: record.memo, key: UUID(), occurrenceId: occurrenceId)
        } catch { throw StoreError.from(error) }
        let id = try replace(entryId, with: entry, notes: record.notes)
        try tagDebtPayment(id, debt: debt.id, fees: fees)
        let category = chargeCategory(for: debt)
        let newMonth = BudgetMonth.key(for: date, calendar: snapshot.calendar)
        try planInstalments(for: newMonth, category: category)
        if oldMonth != newMonth { try planInstalments(for: oldMonth, category: category) }
        return id
    }

    // MARK: - Money lent to people

    /// Where spending on other people goes when nothing better fits: money sent, or a loan they won't repay
    var peopleCategory: LedgerAccountRecord {
        systemCategory("people", name: "Sent to people", colorHex: "#FF9500", icon: "person.2.fill",
                       group: LedgerAccountRecord.transfersGroup, sortOrder: 97)
    }

    /// Money from family and friends: it arrives, but it isn't pay
    var fromPeopleCategory: LedgerAccountRecord {
        systemCategory("fromPeople", name: "From people", colorHex: "#FF9500", icon: "person.2.fill",
                       group: LedgerAccountRecord.transfersGroup, sortOrder: 97, kind: .income)
    }

    /// Someone's own "Money lent" account, found by name or opened at nothing owed
    func lentAccount(named name: String) throws -> LedgerAccountRecord {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Enter who you lent it to.") }
        if let existing = fetch(LedgerAccountRecord.self).first(where: {
            $0.kind == .lent && !$0.archived && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) { return existing }
        return try createAccount(name: trimmed, kind: .lent, opening: .zero(currency), openingDate: snapshot.today,
                                 colorHex: "#FF9500")
    }

    /// Money handed to someone who'll pay it back: it becomes what they owe you, not spending
    @discardableResult
    func lend(_ amount: Money, to personId: UUID, from accountId: UUID, date: Date, memo: String = "") throws -> UUID {
        guard let person = account(personId), person.kind == .lent,
              let from = account(accountId), from.kind.isBalanceSheet, from.kind != .lent else { throw StoreError.notFound }
        do {
            return try post(EntryFactory.transfer(amount, from: from.info, to: person.info, date: date,
                                                  memo: memo.isEmpty ? "Lent to \(person.name)" : memo))
        } catch { throw StoreError.from(error) }
    }

    /// Money owed to or by someone that never went through an account in the app: lent long ago, or borrowed
    /// and already spent. Only what's owed changes; every account balance stays as it is.
    /// `delta` is the change in what they owe you: positive when you lent or paid them back, negative when
    /// you borrowed or they paid you back.
    @discardableResult
    func changeOwed(_ delta: Money, person personId: UUID, date: Date, memo: String) throws -> UUID {
        guard let person = account(personId), person.kind == .lent else { throw StoreError.notFound }
        guard !delta.isZero else { throw StoreError.invalid("Enter an amount greater than zero.") }
        let owed = snapshot.balance(person.id)
        // Paying back can't go past what's owed, either way
        if delta.isNegative, owed.isPositive { try checkOwedBy(person, covers: delta.magnitude) }
        if delta.isPositive, owed.isNegative, -owed < delta {
            throw StoreError.invalid("You owe \(person.name) \(MoneyFormat.string(-owed)). Lower the amount.")
        }
        do {
            return try post(EntryFactory.adjustment(delta, account: person.info, equity: equityAccount.info, date: date, reason: memo))
        } catch { throw StoreError.from(error) }
    }

    /// Some or all of a loan to someone coming back
    @discardableResult
    func receiveRepayment(_ amount: Money, from personId: UUID, into accountId: UUID, date: Date, memo: String = "") throws -> UUID {
        guard let person = account(personId), person.kind == .lent,
              let into = account(accountId), into.kind.isBalanceSheet, into.kind != .lent else { throw StoreError.notFound }
        try checkOwedBy(person, covers: amount)
        do {
            return try post(EntryFactory.transfer(amount, from: person.info, to: into.info, date: date,
                                                  memo: memo.isEmpty ? "Paid back by \(person.name)" : memo))
        } catch { throw StoreError.from(error) }
    }

    /// Money someone lends you: it lands in your account and becomes what you owe them
    @discardableResult
    func borrow(_ amount: Money, from personId: UUID, into accountId: UUID, date: Date, memo: String = "") throws -> UUID {
        guard let person = account(personId), person.kind == .lent,
              let into = account(accountId), into.kind.isBalanceSheet, into.kind != .lent else { throw StoreError.notFound }
        do {
            return try post(EntryFactory.transfer(amount, from: person.info, to: into.info, date: date,
                                                  memo: memo.isEmpty ? "Borrowed from \(person.name)" : memo))
        } catch { throw StoreError.from(error) }
    }

    /// Some or all of what you owe someone, paid back
    @discardableResult
    func payBack(_ amount: Money, to personId: UUID, from accountId: UUID, date: Date, memo: String = "") throws -> UUID {
        guard let person = account(personId), person.kind == .lent,
              let from = account(accountId), from.kind.isBalanceSheet, from.kind != .lent else { throw StoreError.notFound }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        try checkYouOwe(person, covers: amount)
        do {
            return try post(EntryFactory.transfer(amount, from: from.info, to: person.info, date: date,
                                                  memo: memo.isEmpty ? "Paid back to \(person.name)" : memo))
        } catch { throw StoreError.from(error) }
    }

    private func checkYouOwe(_ person: LedgerAccountRecord, covers amount: Money) throws {
        let owe = -snapshot.balance(person.id)
        if owe < amount {
            throw StoreError.invalid("You owe \(person.name) \(MoneyFormat.string(Money.max(owe, .zero(owe.currency)))). Lower the amount.")
        }
    }

    /// A move from one of your money accounts to another, with no person or loan involved
    func isMoveBetweenOwnMoney(_ record: EntryRecord) -> Bool {
        record.kind == .transfer && record.lines.count == 2 && record.lines.allSatisfy {
            account($0.accountId).map { $0.kind.isAsset && $0.kind != .lent } ?? false
        }
    }

    /// Whether this entry can be recorded again as paying someone back. A split bill can't: it already has people on it.
    func canRecordAsPayBack(_ record: EntryRecord) -> Bool {
        guard record.status == .posted else { return false }
        if record.kind == .transfer { return isMoveBetweenOwnMoney(record) }
        return record.kind == .expense && !record.lines.contains { account($0.accountId)?.kind == .lent }
    }

    /// Money saved as spending, or as a move to another of your accounts, that really paid someone back:
    /// it's recorded again as a payment from the account it left, so it lowers what you owe them
    @discardableResult
    func recordAsPayBack(_ entryId: UUID, person personId: UUID) throws -> UUID {
        guard let record = entryRecord(entryId), canRecordAsPayBack(record),
              let person = account(personId), person.kind == .lent,
              let line = record.lines.first(where: { $0.minorUnits < 0 && (account($0.accountId)?.kind.isBalanceSheet ?? false) }),
              let own = account(line.accountId) else { throw StoreError.notFound }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        try checkYouOwe(person, covers: amount)
        let entry: Entry
        do {
            entry = try EntryFactory.transfer(amount, from: own.info, to: person.info, date: record.date,
                                              memo: ownName(record.memo) ?? "Paid back to \(person.name)")
        } catch { throw StoreError.from(error) }
        return try replace(entryId, with: entry, notes: record.notes)
    }

    /// When someone said they'd pay back, or you said you would
    func setOwedBackBy(_ date: Date?, for personId: UUID) throws {
        guard let person = account(personId), person.kind == .lent else { throw StoreError.notFound }
        person.owedBackBy = date
        person.updatedAt = now()
        try commit()
    }

    /// What someone won't pay back stops counting as theirs and becomes money spent on them
    @discardableResult
    func forgive(_ amount: Money, owedBy personId: UUID, date: Date) throws -> UUID {
        guard let person = account(personId), person.kind == .lent else { throw StoreError.notFound }
        try checkOwedBy(person, covers: amount)
        do {
            return try post(EntryFactory.expense(amount, from: person.info, category: peopleCategory.info, date: date,
                                                 memo: "Not paid back by \(person.name)"))
        } catch { throw StoreError.from(error) }
    }

    /// Money sent to someone that was recorded as spending (or money back recorded as income) is
    /// recorded again as lent (or repaid), so it moves what they owe you instead
    @discardableResult
    func recordAsLending(_ entryId: UUID, person personId: UUID) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted, [.expense, .income].contains(record.kind),
              let person = account(personId), person.kind == .lent,
              let line = ownLine(of: record), let own = account(line.accountId) else { throw StoreError.notFound }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        let entry: Entry
        do {
            if record.kind == .expense {
                entry = try EntryFactory.transfer(amount, from: own.info, to: person.info, date: record.date,
                                                  memo: ownName(record.memo) ?? "Lent to \(person.name)")
            } else {
                // More than they owed means they lent you the rest
                entry = try EntryFactory.transfer(amount, from: person.info, to: own.info, date: record.date,
                                                  memo: ownName(record.memo) ?? "From \(person.name)")
            }
        } catch let error as StoreError { throw error } catch { throw StoreError.from(error) }
        return try replace(entryId, with: entry, notes: record.notes)
    }

    /// The line on one of your own accounts, not a person's
    private func ownLine(of record: EntryRecord) -> LineRecord? {
        record.lines.first { account($0.accountId).map { $0.kind.isBalanceSheet && $0.kind != .lent } ?? false }
    }

    // MARK: - Bank messages: joining, separating, restoring

    static let joinedMessagesReason = "Joined from 2 bank messages about the same payment. If they were separate payments, tap These were separate payments."

    /// The entry an id became after edits, if it's still in effect
    func currentEntryId(from id: UUID) -> UUID? {
        guard var record = entryRecord(id) else { return nil }
        for _ in 0..<20 {
            if record.status == .posted { return record.id }
            let rid = record.id
            guard let next = fetch(EntryRecord.self, #Predicate { $0.replacesId == rid }).first else { return nil }
            record = next
        }
        return nil
    }

    /// A second bank message told of a movement already saved: keep the better name and the reference,
    /// and put the entry on To check so the person can see it was joined
    func joinMessage(_ entryId: UUID, name: String, reference: String?, accountHint: String? = nil) throws {
        guard let record = entryRecord(entryId), record.status == .posted else { throw StoreError.notFound }
        // The account this message names, so saying which account it is later finds this entry too
        if record.cardHint == nil, let accountHint { record.cardHint = Self.accountLinkKey(accountHint) }
        if !namesWho(record), CaptureMatcher.saysWho(name) { record.memo = name }
        if record.reference == nil, let reference { record.reference = reference }
        record.needsReview = true
        record.reviewReason = Self.joinedMessagesReason
        record.updatedAt = now()
        context.insert(AuditRecord(action: "entry.joined", subjectId: entryId,
                                   summary: "Joined a second bank message into \"\(record.memo)\""))
        try commit()
    }

    /// Saved on its own, but maybe the same movement as another entry: it says so on To check
    func flagMaybeSame(_ entryId: UUID, as other: UUID) throws {
        guard let record = entryRecord(entryId), let theirs = entryRecord(other) else { return }
        record.needsReview = true
        record.reviewReason = "Maybe the same as \"\(theirs.memo)\" (\(describe(theirs.entry))) at \(theirs.date.formatted(date: .omitted, time: .shortened))."
        record.updatedAt = now()
        try commit()
    }

    /// Brings back a deleted entry, unless it was replaced by an edit (the edit is what's in effect)
    func restore(_ entryId: UUID) throws {
        guard let record = entryRecord(entryId), record.status == .void else { throw StoreError.notFound }
        guard fetch(EntryRecord.self, #Predicate { $0.replacesId == entryId }).isEmpty else {
            throw StoreError.invalid("This was changed after, so the changed one is what counts. Open that one instead.")
        }
        let entry = record.entry
        if let occId = entry.occurrenceId, let occ = fetch(OccurrenceRecord.self, #Predicate { $0.id == occId }).first,
           let item = plannedItem(occ.itemId) {
            try checkNotOverpaying(occ.occurrence, item: item, by: paymentAmount(of: entry, direction: item.direction))
        }
        record.status = .posted
        record.updatedAt = now()
        if let occ = record.occurrenceId { applyPayment(of: entry, to: occ) }
        context.insert(AuditRecord(action: "entry.restored", subjectId: entryId,
                                   summary: "Restored \"\(entry.memo)\" (\(describe(entry)))"))
        try commit()
    }

    static let mergedAwayAction = "entry.mergedAway"

    /// Why an entry no longer counts. Only `deleted` was the person deleting it; the others were joined
    /// with or changed into another entry, which is where its money is counted now.
    enum Removal: Hashable {
        /// Deleted by the person, with the reason they gave
        case deleted(reason: String?)
        /// The same payment saved twice: joined into another entry, counted once there
        case merged(into: UUID?)
        /// Half of a move between accounts, now counted in the move
        case joinedIntoMove(into: UUID?)
        /// The bank reversed it
        case reversed
        /// Edited: the changed one counts instead
        case changed(into: UUID?)
        /// A change that was undone; the entry before it counts again
        case undone

        /// A short word for lists
        var tag: String {
            switch self {
            case .deleted: "Deleted"
            case .merged, .joinedIntoMove: "Merged"
            case .reversed: "Reversed"
            case .changed: "Changed"
            case .undone: "Undone"
            }
        }

        /// The entry its money is counted in now
        var linked: UUID? {
            switch self {
            case .merged(let id), .joinedIntoMove(let id), .changed(let id): id
            default: nil
            }
        }
    }

    /// Why each entry that no longer counts went, worked out in one pass
    func removals() -> [UUID: Removal] {
        let voided = fetch(EntryRecord.self, #Predicate { $0.statusRaw == "void" })
        guard !voided.isEmpty else { return [:] }
        let all = fetch(EntryRecord.self)
        var replacedBy: [UUID: UUID] = [:]
        for r in all { if let was = r.replacesId { replacedBy[was] = r.id } }
        let posted = Set(all.filter { $0.status == .posted }.map(\.id))
        let voidAction = "entry.voided", mergedAway = Self.mergedAwayAction, mergedAction = "entry.merged"
        let voids = Dictionary(fetch(AuditRecord.self, #Predicate { $0.action == voidAction }).map { ($0.subjectId, $0.reason) },
                               uniquingKeysWith: { a, _ in a })
        let away = Dictionary(fetch(AuditRecord.self, #Predicate { $0.action == mergedAway }).map { ($0.subjectId, $0.reason) },
                              uniquingKeysWith: { a, _ in a })
        let merges = fetch(AuditRecord.self, #Predicate { $0.action == mergedAction })
        var result: [UUID: Removal] = [:]
        for record in voided {
            let id = record.id
            if let next = replacedBy[id] {
                result[id] = .changed(into: currentEntryId(from: next))
            } else if let was = record.replacesId, posted.contains(was) {
                result[id] = .undone
            } else if let link = away[id] {
                result[id] = .merged(into: link.flatMap(UUID.init(uuidString:)).flatMap(currentEntryId(from:)))
            } else if let reason = voids[id] {
                if let reason, reason.hasPrefix(Self.pairedReason) {
                    result[id] = .joinedIntoMove(into: moveHolding(record)?.id)
                } else if let reason, reason.hasPrefix(Self.reversedReason) {
                    result[id] = .reversed
                } else {
                    result[id] = .deleted(reason: reason)
                }
            } else if let merge = merges.first(where: { $0.summary.hasPrefix("Joined \"\(record.memo)\" (\(describe(record.entry)))") }) {
                // Joined before the link was kept: the merge's own record names it
                result[id] = .merged(into: currentEntryId(from: merge.subjectId))
            } else if let twin = alreadyRecorded(like: id) {
                // Hidden by the app without a record of why, with its twin still counted: joined
                result[id] = .merged(into: twin.id)
            } else {
                result[id] = .deleted(reason: nil)
            }
        }
        return result
    }

    func removal(of entryId: UUID) -> Removal? {
        guard entryRecord(entryId)?.status == .void else { return nil }
        return removals()[entryId]
    }

    /// The move between accounts that now counts this half: same account and amount, within 3 days
    private func moveHolding(_ half: EntryRecord) -> EntryRecord? {
        let sides = half.lines.filter { account($0.accountId)?.kind.isBalanceSheet == true }.map { "\($0.accountId)|\($0.minorUnits)" }
        let transfer = EntryKind.transfer.rawValue
        return fetch(EntryRecord.self, #Predicate { $0.statusRaw == "posted" && $0.kindRaw == transfer }).first { move in
            abs(move.date.timeIntervalSince(half.date)) <= 3 * 86_400 && move.lines.contains { sides.contains("\($0.accountId)|\($0.minorUnits)") }
        }
    }

    /// Entries the person deleted that can still come back, newest first. Ones joined into
    /// another entry or changed aren't here: their money still counts, in that other entry.
    var restorableEntries: [EntryRecord] {
        let removals = removals()
        return fetch(EntryRecord.self, #Predicate { $0.statusRaw == "void" })
            .filter { if case .deleted = removals[$0.id] { return true } else { return false } }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Entries joined into another (the same payment saved twice, or half of a move), newest first
    var mergedEntries: [(record: EntryRecord, removal: Removal)] {
        let removals = removals()
        return fetch(EntryRecord.self, #Predicate { $0.statusRaw == "void" }).compactMap { r in
            guard let removal = removals[r.id] else { return nil }
            switch removal {
            case .merged, .joinedIntoMove: return (r, removal)
            default: return nil
            }
        }.sorted { $0.record.updatedAt > $1.record.updatedAt }
    }

    /// An entry that's in place now and looks like this deleted one (same account and amount, within 3 days),
    /// so bringing the deleted one back would count it twice: it may have come back by a statement or by hand
    func alreadyRecorded(like entryId: UUID) -> EntryRecord? {
        guard let deleted = entryRecord(entryId) else { return nil }
        let sides = deleted.lines.filter { account($0.accountId)?.kind.isBalanceSheet == true }
            .map { "\($0.accountId)|\($0.minorUnits)" }
        guard !sides.isEmpty else { return nil }
        let window: TimeInterval = 3 * 86_400
        return fetch(EntryRecord.self, #Predicate { $0.statusRaw == "posted" }).first { other in
            other.id != entryId && abs(other.date.timeIntervalSince(deleted.date)) <= window
                && other.lines.contains { sides.contains("\($0.accountId)|\($0.minorUnits)") }
        }
    }

    /// Brings back several deleted entries. Ones that look already recorded are left out unless asked;
    /// returns how many came back and how many were left out
    @discardableResult
    func restore(_ entryIds: [UUID], includingLookAlikes: Bool = false) throws -> (restored: Int, skipped: Int) {
        var restored = 0, skipped = 0
        for id in entryIds {
            if !includingLookAlikes, alreadyRecorded(like: id) != nil { skipped += 1; continue }
            do { try restore(id); restored += 1 } catch { skipped += 1 }
        }
        return (restored, skipped)
    }

    /// A move between your accounts made from two halves goes back to being those two entries
    func unpairTransfer(_ transferId: UUID) throws -> [UUID] {
        guard let transfer = entryRecord(transferId), transfer.status == .posted, transfer.kind == .transfer,
              let originalId = transfer.replacesId, let original = entryRecord(originalId), original.status == .void else {
            throw StoreError.invalid("This wasn't made from two items, so there's nothing to go back to. Edit it instead.")
        }
        let moved = transfer.lines.filter { $0.minorUnits > 0 }.reduce(Int64(0)) { $0 + $1.minorUnits }
        let voided = "entry.voided"
        let paired = fetch(AuditRecord.self, #Predicate { $0.action == voided }).filter {
            ($0.reason ?? "").hasPrefix(Self.pairedReason)
        }.map(\.subjectId)
        let twin = paired.compactMap(entryRecord).filter { r in
            r.status == .void && [.expense, .income].contains(r.kind) && r.id != originalId
                && r.lines.contains { abs($0.minorUnits) == moved }
                && abs(r.date.timeIntervalSince(transfer.date)) <= 3 * 86_400
        }.min { abs($0.date.timeIntervalSince(transfer.date)) < abs($1.date.timeIntervalSince(transfer.date)) }
        let before = transfer.entry
        transfer.status = .void
        transfer.updatedAt = now()
        original.status = .posted
        original.updatedAt = now()
        original.needsReview = true
        twin?.status = .posted
        twin?.updatedAt = now()
        let person = transfer.lines.first { account($0.accountId)?.kind == .lent }
        let what = person.map { p in
            let name = account(p.accountId)?.name ?? ""
            return p.minorUnits > 0 ? "money lent to \(name)" : "money from \(name)"
        } ?? "a move between your accounts"
        context.insert(AuditRecord(action: "entry.unpaired", subjectId: transferId,
                                   summary: "\"\(before.memo)\" (\(describe(before))) is no longer \(what)"))
        try commit()
        return [original.id] + (twin.map { [$0.id] } ?? [])
    }

    /// Undoes `unpairTransfer`
    func repairTransfer(_ transferId: UUID, halves: [UUID]) throws {
        guard let transfer = entryRecord(transferId), transfer.status == .void else { throw StoreError.notFound }
        for id in halves { entryRecord(id)?.status = .void }
        transfer.status = .posted
        transfer.updatedAt = now()
        try commit()
    }

    /// Changes one bank-message record, e.g. once its message became an entry of its own
    func updateCaptureTrace(_ trace: CaptureTrace) {
        let id = trace.id
        guard let audit = fetch(AuditRecord.self, #Predicate { $0.id == id }).first else { return }
        audit.reason = trace.encoded
        audit.summary = trace.headline
        if let entry = trace.entryId { audit.subjectId = entry }
        try? commit()
    }

    /// Removes the bank-message and Wallet records only; entries stay as they are
    func clearCaptureTraces() throws {
        let action = CaptureTrace.action
        for audit in fetch(AuditRecord.self, #Predicate { $0.action == action }) { context.delete(audit) }
        try commit()
    }

    /// The records of the messages that made or joined this entry, oldest first
    func captureTraces(forEntry entryId: UUID) -> [CaptureTrace] {
        captureTraces.filter { t in t.entryId.flatMap { currentEntryId(from: $0) } == entryId }.reversed()
    }

    // MARK: - Moves between your own accounts

    /// Money that only moved between two of your accounts but was saved as spending or income (a bank
    /// message calling it money sent to someone, say) is recorded again as a transfer. When the other
    /// account already shows the same money arriving or leaving, that was the same move, so it's
    /// folded in rather than counted twice
    @discardableResult
    /// An entry's own name, or nil when it only carries a category's name ("Other spending" for a bank
    /// message with no shop in it). A move between accounts or a loan then gets a name that says where
    /// the money went, rather than the name of a category it no longer belongs to.
    func ownName(_ memo: String) -> String? {
        let name = memo.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let categories = snapshot.accountRecords.filter { $0.kind.isCategory }.map { $0.name.lowercased() }
        return categories.contains(name.lowercased()) ? nil : name
    }

    func recordAsTransfer(_ entryId: UUID, other otherId: UUID) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted, [.expense, .income].contains(record.kind),
              let line = ownLine(of: record), let own = account(line.accountId),
              let other = account(otherId), other.kind.isBalanceSheet, other.kind != .lent, other.id != own.id else {
            throw StoreError.notFound
        }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        let entry: Entry
        do {
            entry = record.kind == .expense
                ? try EntryFactory.transfer(amount, from: own.info, to: other.info, date: record.date,
                                            memo: ownName(record.memo) ?? "To \(other.name)")
                : try EntryFactory.transfer(amount, from: other.info, to: own.info, date: record.date,
                                            memo: ownName(record.memo) ?? "From \(other.name)")
        } catch { throw StoreError.from(error) }
        let twin = transferTwin(of: record, in: other.id)
        let before = record.entry
        let fresh = try stageReplacement(entryId, with: entry, notes: record.notes)
        if let twin {
            let theirs = twin.entry
            twin.status = .void
            twin.updatedAt = now()
            context.insert(AuditRecord(action: "entry.voided", subjectId: twin.id,
                                       summary: "Deleted \"\(theirs.memo)\" (\(describe(theirs)))",
                                       reason: "\(Self.pairedReason) \"\(before.memo)\""))
        }
        context.insert(AuditRecord(action: "entry.edited", subjectId: fresh.id,
                                   summary: "Changed \"\(before.memo)\" (\(describe(before))) to \(describe(fresh))"))
        try commit()
        return fresh.id
    }

    // MARK: - Saying what an entry really was

    /// What a person can say an entry really was. Every change keeps the amount, date, note and where it
    /// came from; the original stays in History, and `undoChange` puts it back.
    enum EntryChange {
        /// Money in that was money out, or the other way round
        case flip
        /// A plain income or spending entry on this account again: a move, loan payment or lending that wasn't
        case plain(keeping: UUID)
        case transfer(other: UUID)
        case lending(person: UUID)
        case payBack(person: UUID)
        case debtPayment(debt: UUID, from: UUID, amount: Money, interest: Money, fees: Money, date: Date)
    }

    /// The one way every "It was something else" choice is saved. Returns the entry now in effect.
    /// A bank message changed this way is remembered (`learn`), so the next one like it is saved the same way.
    @discardableResult
    func change(_ entryId: UUID, to change: EntryChange, learn: Bool = true) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted else { throw StoreError.notFound }
        let rule = learn ? captureRule(for: record, change: change) : nil
        let id: UUID
        switch change {
        case .flip: id = try flipDirection(entryId)
        case .plain(let keeping): id = try makePlain(entryId, keeping: keeping)
        case .transfer(let other):
            try checkSameCurrency(record, other)
            id = try recordAsTransfer(entryId, other: other)
        case .lending(let person):
            try checkSameCurrency(record, person)
            id = try recordAsLending(entryId, person: person)
        case .payBack(let person):
            try checkSameCurrency(record, person)
            id = try recordAsPayBack(entryId, person: person)
        case .debtPayment(let debt, let from, let amount, let interest, let fees, let date):
            try checkSameCurrency(record, debt)
            id = try recordAsDebtPayment(entryId, debt: debt, from: from, amount: amount, interest: interest, fees: fees, date: date)
        }
        if let rule { try updateSettings { $0.captureRules = CaptureRule.learning(rule, in: $0.captureRules) } }
        return id
    }

    // MARK: - Remembering what bank messages really were

    /// What to remember when a bank message's entry is changed: only a change to the entry as it arrived
    private func captureRule(for record: EntryRecord, change: EntryChange) -> CaptureRule? {
        guard record.source == .sms, [.expense, .income].contains(record.kind),
              let key = CaptureRule.key(record.memo), let own = ownLine(of: record)?.accountId else { return nil }
        let kind: CaptureRule.Kind, other: UUID?
        switch change {
        case .flip: (kind, other) = (.flip, nil)
        case .transfer(let id): (kind, other) = (.transfer, id)
        case .lending(let id): (kind, other) = (.lending, id)
        case .payBack(let id): (kind, other) = (.payBack, id)
        case .debtPayment(let debt, _, _, _, _, _): (kind, other) = (.debtPayment, debt)
        case .plain: return nil
        }
        return CaptureRule(key: key, arrivedAsIncome: record.kind == .income, accountId: own, kind: kind, otherId: other, learnedAt: now())
    }

    /// Forgets what was learned from this entry, when the change is undone
    private func forgetCaptureRule(for original: EntryRecord) {
        guard original.source == .sms, [.expense, .income].contains(original.kind),
              let key = CaptureRule.key(original.memo), let own = ownLine(of: original)?.accountId else { return }
        settings.captureRules = CaptureRule.forgetting(key: key, income: original.kind == .income, accountId: own, in: settings.captureRules)
    }

    /// A bank message just saved, done the way the person did the last one like it. It stays on To check
    /// saying so. nil when there's no rule, or the rule no longer fits (the loan was paid off, say).
    @discardableResult
    func applyCaptureRule(to entryId: UUID) -> UUID? {
        guard let record = entryRecord(entryId), record.status == .posted, record.source == .sms,
              [.expense, .income].contains(record.kind), let line = ownLine(of: record),
              let rule = CaptureRule.match(memo: record.memo, income: record.kind == .income, accountId: line.accountId,
                                           in: settings.captureRules) else { return nil }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        let change: EntryChange
        let said: String
        switch rule.kind {
        case .flip:
            change = .flip
            said = record.kind == .income ? "money out" : "money in"
        case .transfer:
            guard let other = rule.otherId.flatMap(account), !other.archived else { return nil }
            change = .transfer(other: other.id)
            said = "a move \(record.kind == .income ? "from" : "to") \(other.name)"
        case .lending:
            guard let person = rule.otherId.flatMap(account), !person.archived else { return nil }
            change = .lending(person: person.id)
            said = record.kind == .income ? "money from \(person.name)" : "money lent to \(person.name)"
        case .payBack:
            guard let person = rule.otherId.flatMap(account), !person.archived else { return nil }
            change = .payBack(person: person.id)
            said = "paying \(person.name) back"
        case .debtPayment:
            guard let debt = rule.otherId.flatMap(account), !debt.archived, debt.kind.isLiability else { return nil }
            let split = DebtCalculator.split(payment: amount, owed: snapshot.balance(debt.id).negated,
                                             annualRateBps: debt.debtRateBps ?? 0)
            guard split.overpaid.isZero else { return nil }
            change = .debtPayment(debt: debt.id, from: line.accountId, amount: amount, interest: split.interest,
                                  fees: .zero(amount.currency), date: record.date)
            said = "a payment to \(debt.name)"
        }
        guard let id = try? self.change(entryId, to: change, learn: false), let fresh = entryRecord(id) else { return nil }
        fresh.needsReview = true
        fresh.reviewReason = "Saved as \(said), like the last one. If that's wrong, tap It was something else."
        try? commit()
        return id
    }

    /// Whether money in could be money out (or back): a plain entry on one of your accounts, not paying a bill
    func canFlip(_ record: EntryRecord) -> Bool {
        guard record.status == .posted, [.expense, .income].contains(record.kind), record.occurrenceId == nil,
              record.lines.count == 2, ownLine(of: record) != nil else { return false }
        return !record.lines.contains { account($0.accountId)?.kind == .lent }
    }

    /// Money in saved as money out, or money out saved as money in (a bank saying it "received" your loan
    /// payment, say): the same amount on the same account, going the other way, in a fitting category
    @discardableResult
    func flipDirection(_ entryId: UUID) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted, [.expense, .income].contains(record.kind) else {
            throw StoreError.notFound
        }
        if record.occurrenceId != nil {
            throw StoreError.invalid("This pays a bill. Unlink it from the bill first, then change it.")
        }
        guard canFlip(record), let line = ownLine(of: record), let own = account(line.accountId) else {
            throw StoreError.invalid("This one has more than one part. Edit it instead.")
        }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        let toIncome = record.kind == .expense
        let category = try plainCategory(income: toIncome, memo: record.memo)
        let entry: Entry
        do {
            entry = toIncome
                ? try EntryFactory.income(amount, to: own.info, category: category.info, date: record.date, memo: record.memo)
                : try EntryFactory.expense(amount, from: own.info, category: category.info, date: record.date, memo: record.memo)
        } catch { throw StoreError.from(error) }
        return try replace(entryId, with: entry, notes: record.notes)
    }

    /// The account a plain entry made from this one could stay on: one of your own money accounts in it
    func plainChoices(_ record: EntryRecord) -> [(account: UUID, income: Bool)] {
        guard record.status == .posted else { return [] }
        switch record.kind {
        case .transfer, .debtPayment:
            return record.lines.compactMap { line in
                guard let a = account(line.accountId), a.kind.isAsset, a.kind != .lent, line.minorUnits != 0 else { return nil }
                return (a.id, line.minorUnits > 0)
            }
        default: return []
        }
    }

    /// A move, loan payment or lending entry that was really just money leaving (or arriving in) one of your
    /// accounts: it becomes plain spending or income there, and the loan, person or other account goes back
    @discardableResult
    func makePlain(_ entryId: UUID, keeping accountId: UUID) throws -> UUID {
        guard let record = entryRecord(entryId),
              let choice = plainChoices(record).first(where: { $0.account == accountId }),
              let own = account(accountId),
              let line = record.lines.first(where: { $0.accountId == accountId }) else { throw StoreError.notFound }
        let amount = Money(minorUnits: line.minorUnits, currency: line.currency).magnitude
        let category = try plainCategory(income: choice.income, memo: record.memo)
        let entry: Entry
        do {
            entry = choice.income
                ? try EntryFactory.income(amount, to: own.info, category: category.info, date: record.date, memo: record.memo)
                : try EntryFactory.expense(amount, from: own.info, category: category.info, date: record.date, memo: record.memo)
        } catch { throw StoreError.from(error) }
        let id = try replace(entryId, with: entry, notes: record.notes)
        // A plain entry pays no bill and no loan; the original keeps its link, for Undo
        if let fresh = entryRecord(id) {
            if let occ = fresh.occurrenceId {
                removePayment(of: fresh.entry, from: occ)
                fresh.occurrenceId = nil
            }
            fresh.debtId = nil
            fresh.debtFeesMinor = nil
        }
        try commit()
        return id
    }

    /// Puts an entry back the way it was before a change: the change is removed, the original and anything
    /// the change took away with it (`alsoRestore`, like the other half of a move) count again
    func undoChange(_ newId: UUID, alsoRestore: [UUID] = []) throws {
        guard let fresh = entryRecord(newId), fresh.status == .posted, let originalId = fresh.replacesId,
              let original = entryRecord(originalId), original.status == .void else {
            throw StoreError.invalid("This was changed again since, so it can't be undone here.")
        }
        let now = fresh.entry
        fresh.status = .void
        fresh.updatedAt = self.now()
        if let occ = fresh.occurrenceId { removePayment(of: now, from: occ) }
        original.status = .posted
        original.updatedAt = self.now()
        if let occ = original.occurrenceId { applyPayment(of: original.entry, to: occ) }
        for id in alsoRestore {
            guard let other = entryRecord(id), other.status == .void else { continue }
            other.status = .posted
            other.updatedAt = self.now()
        }
        forgetCaptureRule(for: original)
        context.insert(AuditRecord(action: "entry.changeUndone", subjectId: originalId,
                                   summary: "Put back \"\(original.memo)\" (\(describe(original.entry)))"))
        try commit()
    }

    private func checkSameCurrency(_ record: EntryRecord, _ otherId: UUID) throws {
        guard let line = ownLine(of: record) ?? record.lines.first, let other = account(otherId) else { return }
        guard other.currency == line.currency else {
            throw StoreError.invalid("\(other.name) is in \(other.currency) and this is in \(line.currency). Choose one in the same currency.")
        }
    }

    /// "Other income" or "Other spending", or the loan category for a loan instalment with no loan to pay
    private func plainCategory(income: Bool, memo: String) throws -> LedgerAccountRecord {
        if !income, CategoryRules.isLoanPayment(memo) { return loanCategory }
        let kind: AccountKind = income ? .income : .expense
        let name = income ? "Other income" : "Other spending"
        if let found = fetch(LedgerAccountRecord.self).first(where: { $0.kind == kind && !$0.archived && $0.name == name }) {
            return found
        }
        return try createCategory(name: name, kind: kind, group: "Other", icon: "ellipsis.circle.fill")
    }

    // MARK: - One payment saved twice

    /// What a merge did, so it can be put back exactly
    struct Merge {
        /// The entry in effect now
        let kept: UUID
        /// The entry the kept one was before it took the other's details, when it changed
        let keptBefore: UUID?
        let dropped: UUID
        /// The message records as they were before they moved to the kept entry
        let traces: [CaptureTrace]
    }

    /// Entries that could be this same payment saved twice (a bank message and a typed entry, say): the same
    /// kind of entry for the same amount within a few days, the same account first, then the closest in time
    func mergeCandidates(for record: EntryRecord, limit: Int = 3) -> [EntryRecord] {
        guard record.status == .posted, [.expense, .income, .transfer].contains(record.kind) else { return [] }
        let size = Self.size(of: record)
        let mine = ownLine(of: record)?.accountId
        let days: TimeInterval = 4 * 86_400
        let from = record.date.addingTimeInterval(-days), to = record.date.addingTimeInterval(days)
        let id = record.id, kind = record.kindRaw
        let near = fetch(EntryRecord.self, #Predicate { $0.date >= from && $0.date <= to && $0.kindRaw == kind && $0.id != id })
        return near
            .filter { $0.status == .posted && Self.size(of: $0) == size }
            .sorted { a, b in
                let sameA = ownLine(of: a)?.accountId == mine, sameB = ownLine(of: b)?.accountId == mine
                if sameA != sameB { return sameA }
                return abs(a.date.timeIntervalSince(record.date)) < abs(b.date.timeIntervalSince(record.date))
            }
            .prefix(limit).map { $0 }
    }

    /// What an entry moved, in its currency
    private static func size(of record: EntryRecord) -> Money {
        let lines = record.lines.filter { $0.minorUnits > 0 }
        return Money(minorUnits: lines.reduce(Int64(0)) { $0 + $1.minorUnits }, currency: lines.first?.currency ?? "")
    }

    /// Two entries that are one payment become one, counted once. Nothing is deleted: the extra one is
    /// kept in the history as joined. The one a bank message or Apple Pay saved stays, so later messages and
    /// the bank's balance still find it, and it takes what the person said on the other: a real category
    /// instead of "Other", a name, the bill it pays, notes.
    @discardableResult
    func merge(_ entryId: UUID, into otherId: UUID) throws -> Merge {
        guard let a = entryRecord(entryId), let b = entryRecord(otherId), a.status == .posted, b.status == .posted, a.id != b.id else {
            throw StoreError.notFound
        }
        guard a.kind == b.kind, [.expense, .income, .transfer].contains(a.kind) else {
            throw StoreError.invalid("Only two items of the same kind can be joined.")
        }
        guard Self.size(of: a).currency == Self.size(of: b).currency else {
            throw StoreError.invalid("These are in different currencies, so they can't be the same payment.")
        }
        // The one that arrived by itself stays; otherwise the one chosen to join into
        let (keep, drop) = a.source != nil && b.source == nil ? (a, b) : (b, a)
        let traces = captureTraces.filter { $0.entryId == drop.id }
        let keepEntry = keep.entry, dropEntry = drop.entry

        // The extra one goes first, so the bill it paid is free for the kept one
        drop.status = .void
        drop.updatedAt = now()
        if let occ = drop.occurrenceId { removePayment(of: dropEntry, from: occ) }

        var better = keepEntry
        if keep.kind != .transfer, keep.lines.count == 2, drop.lines.count == 2,
           let keepCategory = keep.lines.first(where: { account($0.accountId)?.kind.isBalanceSheet == false }),
           let dropCategory = drop.lines.first(where: { account($0.accountId)?.kind.isBalanceSheet == false }),
           let keepName = account(keepCategory.accountId)?.name,
           Self.fallbackCategories.contains(keepName), let dropName = account(dropCategory.accountId)?.name,
           !Self.fallbackCategories.contains(dropName) {
            better.lines = better.lines.map { line in
                line.accountId == keepCategory.accountId ? Line(accountId: dropCategory.accountId, amount: line.amount) : line
            }
            if keep.memo.isEmpty || keep.memo == keepName { better.memo = drop.memo.isEmpty ? dropName : drop.memo }
        } else if keep.memo.isEmpty, !drop.memo.isEmpty {
            better.memo = drop.memo
        }
        let carriesBill = keep.occurrenceId == nil && drop.occurrenceId != nil
        if carriesBill { better.occurrenceId = drop.occurrenceId }
        let notes = [keep.notes, drop.notes].filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .joined(separator: "\n")

        var keptId = keep.id
        var keptBefore: UUID?
        if better.lines != keepEntry.lines || better.memo != keepEntry.memo || carriesBill || notes != keep.notes {
            let fresh = Entry(kind: better.kind, date: better.date, cleared: better.cleared, memo: better.memo, lines: better.lines,
                              occurrenceId: better.occurrenceId, reconciledIn: better.reconciledIn)
            keptBefore = keep.id
            keptId = try stageReplacement(keep.id, with: fresh, notes: notes).id
        } else {
            keep.needsReview = false
            keep.reviewReason = nil
            keep.updatedAt = now()
        }
        for var trace in traces {
            trace.entryId = keptId
            trace.joined = true
            trace.maybeSameAs = nil
            if let audit = fetch(AuditRecord.self, #Predicate { $0.id == trace.id }).first {
                audit.reason = trace.encoded
                audit.subjectId = keptId
            }
        }
        context.insert(AuditRecord(action: Self.mergedAwayAction, subjectId: drop.id,
                                   summary: "Joined into \"\(better.memo)\"", reason: keptId.uuidString))
        context.insert(AuditRecord(action: "entry.merged", subjectId: keptId,
                                   summary: "Joined \"\(dropEntry.memo)\" (\(describe(dropEntry))) into \"\(better.memo)\". Counted once.",
                                   reason: "The same payment saved twice"))
        try commit()
        return Merge(kept: keptId, keptBefore: keptBefore, dropped: drop.id, traces: traces)
    }

    /// Puts both entries back as they were before `merge`
    func undoMerge(_ merge: Merge) throws {
        guard let kept = entryRecord(merge.kept), kept.status == .posted, let dropped = entryRecord(merge.dropped), dropped.status == .void else {
            throw StoreError.invalid("This was changed again since, so it can't be undone here.")
        }
        if let beforeId = merge.keptBefore, let before = entryRecord(beforeId) {
            kept.status = .void
            kept.updatedAt = now()
            if let occ = kept.occurrenceId { removePayment(of: kept.entry, from: occ) }
            before.status = .posted
            before.updatedAt = now()
            if let occ = before.occurrenceId { applyPayment(of: before.entry, to: occ) }
        }
        dropped.status = .posted
        dropped.updatedAt = now()
        if let occ = dropped.occurrenceId { applyPayment(of: dropped.entry, to: occ) }
        for trace in merge.traces {
            if let audit = fetch(AuditRecord.self, #Predicate { $0.id == trace.id }).first {
                audit.reason = trace.encoded
                if let entry = trace.entryId { audit.subjectId = entry }
            }
        }
        context.insert(AuditRecord(action: "entry.mergeUndone", subjectId: merge.dropped,
                                   summary: "Put back \"\(dropped.memo)\" (\(describe(dropped.entry))) as its own entry"))
        try commit()
    }

    /// The categories an entry gets when nobody said what it was
    static let fallbackCategories: Set<String> = ["Other income", "Other spending"]

    /// The other half of a move between two of your accounts, saved on its own: the same amount going
    /// the opposite way in that account within a few days. It's removed when the move is recorded, so a
    /// match on amount alone isn't enough: it must carry the same bank reference, or be the only alert
    /// there that was itself saved as money sent to or from someone and not checked yet. Pay, a refund
    /// or anything the person entered or confirmed is never taken for it
    func transferTwin(of record: EntryRecord, in accountId: UUID) -> EntryRecord? {
        let candidates = possibleTransferTwins(of: record, in: accountId)
        let reference = Self.references(of: record)
        let byReference = candidates.filter { !reference.isDisjoint(with: Self.references(of: $0)) }
        if !byReference.isEmpty {
            return byReference.min { abs($0.date.timeIntervalSince(record.date)) < abs($1.date.timeIntervalSince(record.date)) }
        }
        let loose = candidates.filter { looksLikeOtherHalf($0, in: accountId) }
        return loose.count == 1 ? loose[0] : nil
    }

    /// Entries of the same amount going the other way in that account within a few days, whatever they are
    func possibleTransferTwins(of record: EntryRecord, in accountId: UUID) -> [EntryRecord] {
        guard let line = ownLine(of: record), [.expense, .income].contains(record.kind) else { return [] }
        let opposite: EntryKind = record.kind == .expense ? .income : .expense
        let cal = snapshot.calendar
        let day = cal.startOfDay(for: record.date)
        return snapshot.entryRecords.filter { r in
            r.status == .posted && r.id != record.id && r.kind == opposite && r.occurrenceId == nil
                && r.lines.contains { $0.accountId == accountId && $0.minorUnits == -line.minorUnits }
                && abs(cal.dateComponents([.day], from: day, to: cal.startOfDay(for: r.date)).day ?? .max) <= 3
        }
    }

    /// An unchecked alert saved as money sent to or received from someone, in just that account and that category
    private func looksLikeOtherHalf(_ r: EntryRecord, in accountId: UUID) -> Bool {
        guard r.source != nil, r.needsReview, r.lines.count == 2, !r.reconciledInIds.contains(accountId),
              r.cleared != .reconciled else { return false }
        return r.lines.contains { line in
            guard let category = account(line.accountId) else { return false }
            return category.systemRole == "people" || category.systemRole == "fromPeople"
        }
    }

    /// Long numbers in a bank's description, like the reference both banks print for the same move
    static func references(_ memo: String) -> Set<Substring> {
        Set(memo.split { !$0.isNumber }.filter { $0.count >= 6 })
    }

    /// The description's long numbers and the reference its alert gave
    static func references(of record: EntryRecord) -> Set<Substring> {
        references(record.memo).union(record.reference.map { references($0) } ?? [])
    }

    /// Both banks told of the same move between your own accounts, one as money out and the other as
    /// money in, with the same reference: it becomes one transfer, neither spending nor income.
    /// Without a shared reference it's left for the person to say
    @discardableResult
    func pairOwnTransfer(_ entryId: UUID) -> UUID? {
        guard let record = entryRecord(entryId), record.status == .posted, [.expense, .income].contains(record.kind),
              let line = ownLine(of: record), let own = account(line.accountId), own.kind.isAsset else { return nil }
        let refs = Self.references(of: record)
        guard !refs.isEmpty else { return pairByMessages(record, own: own) }
        for other in snapshot.accounts where other.kind.isAsset && other.kind != .lent && other.id != own.id {
            guard let twin = transferTwin(of: record, in: other.id), !refs.isDisjoint(with: Self.references(of: twin)) else { continue }
            // The money-out side says where it went, so it's the one kept
            let (out, into) = record.kind == .expense ? (record.id, other.id) : (twin.id, own.id)
            return try? recordAsTransfer(out, other: into)
        }
        return pairByMessages(record, own: own)
    }

    /// Money out of one of your accounts and in to another, each told by its own bank message within minutes,
    /// with no reference to tie them and neither naming a person: one move between your accounts.
    /// Only when exactly one such other half exists.
    private func pairByMessages(_ record: EntryRecord, own: LedgerAccountRecord) -> UUID? {
        guard record.sourceRaw == Capture.Source.sms.rawValue, !namesWho(record) else { return nil }
        var found: [(twin: EntryRecord, account: UUID)] = []
        for other in snapshot.accounts where other.kind.isAsset && other.kind != .lent && other.id != own.id {
            for twin in possibleTransferTwins(of: record, in: other.id)
            where twin.sourceRaw == Capture.Source.sms.rawValue && !namesWho(twin) && twin.lines.count == 2
                && twin.cleared != .reconciled && !twin.reconciledInIds.contains(other.id)
                // Two different references are two different movements
                && (Self.references(of: twin).isEmpty || Self.references(of: record).isEmpty)
                && abs(twin.date.timeIntervalSince(record.date)) <= CaptureMatcher.messageWindow {
                found.append((twin, other.id))
            }
        }
        guard found.count == 1, let pair = found.first else { return nil }
        let (out, into) = record.kind == .expense ? (record.id, pair.account) : (pair.twin.id, own.id)
        let other = record.kind == .expense ? pair.twin : record
        guard let transfer = try? recordAsTransfer(out, other: into) else { return nil }
        // The half coming in is the same money: it goes, as recordAsTransfer does for the halves it recognises
        if other.status == .posted {
            let theirs = other.entry
            other.status = .void
            other.updatedAt = now()
            context.insert(AuditRecord(action: "entry.voided", subjectId: other.id,
                                       summary: "Deleted \"\(theirs.memo)\" (\(describe(theirs)))",
                                       reason: "\(Self.pairedReason) \"\(theirs.memo)\""))
            try? commit()
        }
        return transfer
    }

    /// Whether an entry's name says who, rather than being its category's name or the bank's channel
    func namesWho(_ record: EntryRecord) -> Bool {
        let categories = Set(record.lines.compactMap { account($0.accountId)?.name })
        return !categories.contains(record.memo) && CaptureMatcher.saysWho(record.memo)
    }

    /// Pairs saved before pairing existed, or that came from a statement on one side
    @discardableResult
    func pairOwnTransfers() -> Int {
        let posted = snapshot.entryRecords.filter { $0.status == .posted }
        let incoming = Set(posted.filter { $0.kind == .income }.flatMap { Self.references(of: $0) })
        guard !incoming.isEmpty else { return 0 }
        let candidates = posted.filter { $0.kind == .expense && !Self.references(of: $0).isDisjoint(with: incoming) }.map(\.id)
        return candidates.filter { pairOwnTransfer($0) != nil }.count
    }

    private func checkOwedBy(_ person: LedgerAccountRecord, covers amount: Money) throws {
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        let owed = snapshot.balance(person.id)
        if owed < amount {
            throw StoreError.invalid("\(person.name) owes you \(MoneyFormat.string(Money.max(owed, .zero(owed.currency)))). Lower the amount.")
        }
    }

    /// Re-splits a recorded payment with the interest and fees from the lender's statement
    @discardableResult
    func resplitDebtPayment(_ entryId: UUID, interest: Money, fees: Money) throws -> UUID {
        guard let record = entryRecord(entryId), record.status == .posted, let parts = debtPaymentParts(record) else {
            throw StoreError.notFound
        }
        guard !interest.isNegative, !fees.isNegative else { throw StoreError.invalid("Interest and fees can't be negative.") }
        guard !(parts.total < interest + fees) else { throw StoreError.invalid("Interest and fees can't be more than the payment.") }
        let principal = parts.total - interest - fees
        let owedBefore = snapshot.balance(parts.debt.id).negated + parts.principal
        if owedBefore < principal { throw StoreError.invalid("That would pay off more than was owed. Raise the interest.") }
        let entry: Entry
        do {
            entry = try EntryFactory.debtPayment(principal: principal, interest: interest, fees: fees,
                                                 from: parts.funding.info, debt: parts.debt.info,
                                                 interestCategory: chargeCategory(for: parts.debt).info, date: record.date,
                                                 memo: record.memo, key: UUID(), occurrenceId: record.occurrenceId)
        } catch { throw StoreError.from(error) }
        let id = try replace(entryId, with: entry, notes: record.notes)
        try tagDebtPayment(id, debt: parts.debt.id, fees: fees)
        return id
    }

    // MARK: - Reserves

    /// Saves money set aside, or a savings goal (a set-aside amount with a target)
    func saveReserve(_ reserve: Reserve) throws {
        guard !reserve.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw StoreError.invalid("Give it a name.") }
        guard !reserve.amount.isNegative else { throw StoreError.invalid("The amount saved can't be negative.") }
        if let target = reserve.target {
            guard target.isPositive else { throw StoreError.invalid("Enter a target greater than zero.") }
        } else {
            guard reserve.amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        }
        try checkFree(reserve.amount, in: reserve.accountId, excluding: reserve.id)
        let id = reserve.id
        if let record = fetch(ReserveRecord.self, #Predicate { $0.id == id }).first {
            record.name = reserve.name
            record.minorUnits = reserve.amount.minorUnits
            record.accountId = reserve.accountId
            record.targetMinor = reserve.target?.minorUnits
            record.targetDate = reserve.targetDate
            record.updatedAt = now()
        } else {
            context.insert(ReserveRecord(reserve))
        }
        context.insert(AuditRecord(action: "reserve.saved", subjectId: reserve.id,
                                   summary: "\(reserve.name): \(MoneyFormat.string(reserve.amount)) set aside"
                                       + (reserve.target.map { " towards \(MoneyFormat.string($0))" } ?? "")))
        try commit()
    }

    /// Adds to a goal. With another account to take it from, the money is also
    /// moved (a transfer); otherwise it's money already in the goal's account.
    func addToGoal(_ id: UUID, amount: Money, from fundingId: UUID?, date: Date, key: UUID) throws {
        guard let record = fetch(ReserveRecord.self, #Predicate { $0.id == id }).first, !record.archived else { throw StoreError.notFound }
        guard !record.applied(key) else { return }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        let moving = fundingId != nil && fundingId != record.accountId
        // Money moved in from elsewhere must come from an account that exists, or nothing is set aside
        if moving {
            guard let from = fundingId.flatMap({ account($0) }), from.kind.isBalanceSheet, from.kind != .lent, !from.archived,
                  account(record.accountId) != nil else {
                throw StoreError.invalid("Choose the account the money comes from.")
            }
        }
        let current = Money(minorUnits: record.minorUnits, currency: record.currency)
        try checkFree(current + amount, in: record.accountId, excluding: id, arriving: moving ? amount : nil)
        if moving, let fundingId, let from = account(fundingId), let to = account(record.accountId) {
            do {
                let entry = try EntryFactory.transfer(amount, from: from.info, to: to.info, date: date,
                                                      memo: "Saving for \(record.name)", key: key)
                insert(entry, notes: "")
            } catch { throw StoreError.from(error) }
        }
        record.minorUnits += amount.minorUnits
        record.remember(key)
        record.updatedAt = now()
        context.insert(AuditRecord(action: "goal.added", subjectId: id,
                                   summary: "Added \(MoneyFormat.string(amount)) to \(record.name)"))
        try commit()
    }

    /// Takes money out of a goal; it stays in the account and becomes spendable again
    func takeFromGoal(_ id: UUID, amount: Money, key: UUID) throws {
        guard let record = fetch(ReserveRecord.self, #Predicate { $0.id == id }).first, !record.archived else { throw StoreError.notFound }
        guard !record.applied(key) else { return }
        guard amount.isPositive else { throw StoreError.invalid("Enter an amount greater than zero.") }
        guard amount.minorUnits <= record.minorUnits else {
            throw StoreError.invalid("Only \(MoneyFormat.string(Money(minorUnits: record.minorUnits, currency: record.currency))) is saved.")
        }
        record.minorUnits -= amount.minorUnits
        record.remember(key)
        record.updatedAt = now()
        context.insert(AuditRecord(action: "goal.taken", subjectId: id,
                                   summary: "Took \(MoneyFormat.string(amount)) from \(record.name)"))
        try commit()
    }

    /// Money set aside can't be more than the account holds, net of other set-aside money
    private func checkFree(_ amount: Money, in accountId: UUID, excluding reserveId: UUID, arriving: Money? = nil) throws {
        let snapshot = self.snapshot
        let free = snapshot.freeToSetAside(in: accountId, excluding: reserveId) + (arriving ?? .zero(amount.currency))
        if free < amount {
            let name = snapshot.account(accountId)?.name ?? "The account"
            throw StoreError.invalid("\(name) only has \(MoneyFormat.string(Money.max(free, .zero(amount.currency)))) that isn't already set aside.")
        }
    }

    /// Money put aside that was released is put aside again
    func restoreReserve(_ id: UUID) throws {
        guard let record = fetch(ReserveRecord.self, #Predicate { $0.id == id }).first, record.archived else {
            throw StoreError.notFound
        }
        record.archived = false
        record.updatedAt = now()
        context.insert(AuditRecord(action: "reserve.restored", subjectId: id, summary: "Put \(record.name) aside again"))
        try commit()
    }

    func releaseReserve(_ id: UUID) throws {
        guard let record = fetch(ReserveRecord.self, #Predicate { $0.id == id }).first else { throw StoreError.notFound }
        record.archived = true
        record.updatedAt = now()
        context.insert(AuditRecord(action: "reserve.released", subjectId: id, summary: "Released \(record.name)"))
        try commit()
    }

    // MARK: - Settings

    func updateSettings(_ change: (SettingsRecord) -> Void) throws {
        change(settings)
        settings.updatedAt = now()
        try commit()
    }

    /// Deletes every record on this device. Asked for explicitly by the person.
    func eraseAllData() throws {
        erasing = true
        defer { erasing = false }
        // One last copy, in case this was a mistake; kept in Files › Nokael Money › Backups until the person deletes it
        let lastCopy = isOnDisk ? try? backupData() : nil
        for type in Schema1.models { try context.delete(model: type) }
        try context.save()
        // The database also keeps its own log of every change (row numbers and times, no amounts);
        // clear it now, and replace the whole file at the next launch so even its counters start again
        if #available(iOS 18, *) { try? context.deleteHistory(HistoryDescriptor<DefaultHistoryTransaction>()) }
        // Files and remembered bits that hold the person's data too: copies made before a restore,
        // exports waiting in the temporary folder, and what notifications remember
        let files = FileManager.default
        if let folder = Self.safetyCopyFolder, files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        if let lastCopy, let folder = Self.safetyCopyFolder {
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            try? lastCopy.write(to: folder.appendingPathComponent("Before deleting everything \(Self.fileStamp(now())).json"),
                                options: [.atomic, .completeFileProtection])
        }
        for url in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] {
            try? files.removeItem(at: url)
        }
        for key in ["notify.budget", "notify.askedCards", "notify.progress"] { UserDefaults.standard.removeObject(forKey: key) }
        ensureSettingsAndSystemAccounts()
        if let database = databaseURL { try? Data().write(to: Self.erasePendingMarker(for: database)) }
        revision += 1
    }

    /// Set while erasing, so the erase's own saves don't cancel the fresh database it asks for
    @ObservationIgnored private var erasing = false
    @ObservationIgnored private var saveObserver: NSObjectProtocol?

    /// The file this store's records are kept in (nil for the in-memory one tests and demos use)
    /// Kept in a file on this iPhone, not only in memory (as in tests and the demo)
    var isOnDisk: Bool { databaseURL != nil }

    private var databaseURL: URL? {
        container.configurations.first { !$0.isStoredInMemoryOnly }?.url
    }

    /// Left beside the database after an erase; while it's there nothing new has been saved,
    /// so the next launch can throw the file away and start a brand-new one
    static func erasePendingMarker(for database: URL) -> URL {
        database.deletingLastPathComponent().appendingPathComponent("erase-pending")
    }

    /// Called before the database is opened: after an erase with nothing saved since, deletes the
    /// database files so the new one keeps nothing of the old, not even row numbers or its change log
    static func replaceErasedDatabase(at database: URL = ModelConfiguration(isStoredInMemoryOnly: false).url) {
        let files = FileManager.default
        let marker = erasePendingMarker(for: database)
        guard files.fileExists(atPath: marker.path) else { return }
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(fileURLWithPath: database.path + suffix)
            if files.fileExists(atPath: file.path) { try? files.removeItem(at: file) }
        }
        try? files.removeItem(at: marker)
    }

    /// Anything saved after an erase is the person's new data, which must never be thrown away
    private func watchSavesAfterErase() {
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.erasing, let database = self.databaseURL else { return }
                let marker = Self.erasePendingMarker(for: database)
                guard FileManager.default.fileExists(atPath: marker.path) else { return }
                try? FileManager.default.removeItem(at: marker)
            }
        }
    }

    // MARK: -

    /// Saves wait while this is above zero, so a batch is kept or undone as one
    @ObservationIgnored private var holdingSaves = 0

    /// Runs several changes as one save: all of them are kept, or, if any fails, none are
    @discardableResult
    func inOneSave<T>(_ body: () throws -> T) throws -> T {
        holdingSaves += 1
        let result: T
        do {
            result = try body()
        } catch {
            holdingSaves -= 1
            if holdingSaves == 0 {
                context.rollback()
                revision += 1
            }
            throw error
        }
        holdingSaves -= 1
        if holdingSaves == 0 { try commit() }
        return result
    }

    func commit() throws {
        // Inside a batch: what's read next must see the change, but nothing is saved yet
        if holdingSaves > 0 {
            revision += 1
            return
        }
        do {
            try context.save()
            revision += 1
        } catch {
            context.rollback()
            revision += 1
            throw StoreError.invalid("Couldn't save. Nothing was changed, please try again.")
        }
    }
}

extension ReserveRecord {
    /// Whether a change with this request key was already made
    func applied(_ key: UUID) -> Bool { lastChangeKey == key || appliedKeys.contains(key) }

    func remember(_ key: UUID) {
        lastChangeKey = key
        appliedKeys = Array((appliedKeys + [key]).suffix(100))
    }
}
