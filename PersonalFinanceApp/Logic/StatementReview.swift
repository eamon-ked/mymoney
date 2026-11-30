//
//  StatementReview.swift
//  Nokael Money
//
//  One statement import, from the file to the entries it adds: reading the
//  CSV, recognising rows already recorded, suggesting where each new row goes
//  and adding the chosen ones. The screen only shows it and passes on taps.
//

import Foundation
import CryptoKit
import NokaelCore

@MainActor
@Observable
final class StatementReview {
    typealias Target = LedgerStore.ImportedRow.Target

    /// One choice for a row, as a menu shows it
    struct Option: Identifiable {
        let target: Target
        let title: String
        let symbol: String
        var id: Target { target }
    }

    let accountId: UUID
    @ObservationIgnored private let store: LedgerStore

    private(set) var fileName = ""
    private(set) var fileText: String?
    private(set) var rows: [StatementRow] = []
    /// Row id → the entry already recorded for it
    private(set) var matched: [Int: UUID] = [:]
    /// Row id → an entry of the same amount close by under another name. Maybe the same, maybe not:
    /// these rows stay in the list, left out until the person ticks them
    private(set) var maybeRecorded: [Int: UUID] = [:]
    var targets: [Int: Target] = [:]
    var skipped: Set<Int> = []
    /// Rows the person checked or corrected by hand: theirs to vouch for, whatever the balance says
    private(set) var fixed: Set<Int> = []
    /// Card statements often list purchases without a minus sign
    var flipSigns = false {
        didSet { if flipSigns != oldValue { parse() } }
    }
    var error: String?
    /// How many entries were added; set once Add is done
    private(set) var added: Int?
    /// Rows still waiting for a suggested category
    private(set) var suggesting = 0
    /// The statement's own account number, when the file names it
    private(set) var ownNumber: String?
    /// Moves to another of the person's accounts that didn't say which: left for them to pick
    private(set) var ownTransfers: Set<Int> = []
    /// Loan instalments for a loan that isn't in the app yet: left for them to pick or add
    private(set) var loanRows: Set<Int> = []
    /// Loans added from this statement, set up once its rows are added
    private var newLoans: Set<UUID> = []
    /// The currency the statement names, when it does
    private(set) var fileCurrency: String?
    /// What the statement says the account held before its first row and after its last
    private(set) var balances: StatementBalances?
    /// The file's column names and the app's guess at which is which
    private(set) var layout: StatementLayout?
    /// For a problem report, never shown or saved: what kind of file it was, and where reading stopped
    private(set) var fileKind = ""
    private(set) var fileBytes = 0
    /// A short code for what went wrong ("unreadableDate", "nothingFound"…); nil when the file was read
    private(set) var failure: String?
    /// The row the reading stopped at, counting from 1 after the column names
    private(set) var failedRow: Int?
    /// A file that isn't a statement at all, such as one of the app's own backups: nothing for a report to help with
    private(set) var wrongFile: WrongFile?

    enum WrongFile: Equatable { case backup, data }

    /// A backup or other data file, which the picker lets through because it's text
    static func wrongFile(_ text: String) -> WrongFile? {
        let start = text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }.first
        guard start == "{" || start == "[",
              (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil else { return nil }
        return text.contains("\"\(Backup.format)\"") ? .backup : .data
    }
    /// The table as the app saw it, kept in memory so a report can describe its shape
    @ObservationIgnored private(set) var seenText: String?
    @ObservationIgnored private(set) var pdfTrace: StatementPDF.Trace?
    /// The person's own choice of columns; nil uses the app's guess
    var columns: StatementColumns? {
        didSet {
            guard columns != oldValue else { return }
            remember(columns)
            parse()
        }
    }
    /// The columns in use: the person's choice, else Apple Intelligence's answer, else the guess
    var columnsInUse: StatementColumns? { columns ?? suggested ?? layout?.guess }
    /// Apple Intelligence's answer to what the values couldn't settle; used only when the file then reads
    private(set) var suggested: StatementColumns?
    /// Ask Apple Intelligence when the values leave a question; off in tests and on iPhones without it
    var askAI = false
    /// How many rows' amounts account for the change in the balance, with the columns in use
    private(set) var balanceCheck: BalanceCheck?
    /// The file was read but the app couldn't tell which column is which: the person picks them
    private(set) var needsColumns = false
    /// A PDF that's locked with a password, kept until it's unlocked
    @ObservationIgnored private var lockedPDF: Data?
    private(set) var needsPassword = false
    /// "Reading page 3 of 12…" while a PDF is read
    private(set) var reading: String?
    @ObservationIgnored private var suggestTask: Task<Void, Never>?

    init(accountId: UUID, store: LedgerStore) {
        self.accountId = accountId
        self.store = store
    }

    private var snapshot: FinanceSnapshot { store.snapshot }
    var appCurrency: String { store.currency }
    var account: LedgerAccountRecord? { snapshot.account(accountId) }

    /// Rows not recorded yet
    var inbox: [StatementRow] { rows.filter { matched[$0.id] == nil } }
    /// Ticked, with a choice: what Add adds
    var ready: [StatementRow] { inbox.filter { !skipped.contains($0.id) && targets[$0.id] != nil } }
    /// Ticked, still without a choice
    var unsorted: [StatementRow] { inbox.filter { !skipped.contains($0.id) && targets[$0.id] == nil } }
    /// Rows the bulk "Put them in…" sorts: not moves between the person's own accounts
    var bulkSortable: [StatementRow] { unsorted.filter { !ownTransfers.contains($0.id) && !loanRows.contains($0.id) } }
    var allSelected: Bool { inbox.allSatisfy { !skipped.contains($0.id) || !canTick($0) } }

    /// Rows the running balance doubts, or with a cell the app couldn't read, that the person hasn't checked yet
    var doubtful: [StatementRow] { inbox.filter { $0.needsALook && !fixed.contains($0.id) } }

    /// A row with an unread date or amount can only be added once the person has put it right
    func canTick(_ row: StatementRow) -> Bool { row.problem == nil || fixed.contains(row.id) }

    /// Why a row needs a look, in plain words; nil when it doesn't
    func doubt(about row: StatementRow) -> String? {
        guard row.needsALook, !fixed.contains(row.id) else { return nil }
        switch row.problem {
        case .date: return "The app couldn't read the date. Check it."
        case .amount: return "The app couldn't read the amount. Check it."
        case nil: break
        }
        switch row.verdict {
        case .signFlipped: return "This may be money in, not money out (or the other way). Check it."
        case .duplicate: return "This looks the same as the row before. It may be there twice."
        case .digitsMisread: return "The amount doesn't match the balance. A number may be misread."
        case .missingRowBefore: return "The balance moved by more than this. A payment above it may be missing."
        case .verified, .unverified: return nil
        }
    }

    /// The person's own date and amount for a row; the balance checks it again
    func fix(_ id: Int, date: Date, amount: Money) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].date = store.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        rows[i].amount = amount
        rows[i].problem = nil
        rows = StatementImport.recheck(rows, flipSigns: flipSigns).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        fixed.insert(id)
        skipped.remove(id)
    }

    /// The person looked and agrees with the row as read
    func confirm(_ id: Int) {
        guard rows.first(where: { $0.id == id })?.problem == nil else { return }
        fixed.insert(id)
        skipped.remove(id)
    }

    /// "3 ready · 1 needs a category · 2 left out"
    var summary: String {
        let left = inbox.count - ready.count - unsorted.count
        var parts = ["\(ready.count) ready"]
        if !unsorted.isEmpty { parts.append("\(unsorted.count) need a category") }
        if left > 0 { parts.append("\(left) left out") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Reading

    func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        fileKind = url.pathExtension.lowercased()
        wrongFile = nil
        guard let data = try? Data(contentsOf: url) else {
            error = "This file can't be read. Choose a CSV or PDF statement from your bank."
            failure = "fileWontOpen"
            return
        }
        fileBytes = data.count
        if StatementPDF.isPDF(data) {
            fileKind = "pdf"
            Task { await loadPDF(data, named: url.lastPathComponent, password: nil) }
            return
        }
        // Excel, OFX and camt.053: banks' own downloads, turned into the same table as a CSV
        if let other = StatementImport.otherFormat(data) {
            fileKind = other.kind
            load(StatementImport.csvText(other.rows), named: url.lastPathComponent)
            return
        }
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) || data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            error = "The app can't read this spreadsheet. In Excel or Numbers, save it as CSV or .xlsx and choose it again."
            failure = "unreadableSpreadsheet"
            return
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            error = "This file can't be read. Choose a CSV or PDF statement from your bank."
            failure = "notText"
            return
        }
        if let wrong = Self.wrongFile(text) {
            wrongFile = wrong
            failure = wrong == .backup ? "backupFile" : "dataFile"
            error = wrong == .backup ? "This is a Nokael Money backup, not a bank statement."
                                     : "This file is not a bank statement."
            return
        }
        load(text, named: url.lastPathComponent)
    }

    /// A PDF statement: its tables become rows, then the same review as a CSV
    func loadPDF(_ data: Data, named name: String, password: String?) async {
        error = nil
        failure = nil
        fileKind = "pdf"
        fileBytes = data.count
        reading = "Reading the statement…"
        defer { reading = nil }
        let trace = StatementPDF.Trace()
        pdfTrace = trace
        do {
            let grid = try await StatementPDF.grid(from: data, password: password, trace: trace) { page, pages in
                self.reading = pages > 1 ? "Reading page \(page) of \(pages)…" : "Reading the statement…"
            }
            lockedPDF = nil
            needsPassword = false
            load(StatementImport.csvText(grid), named: name)
            // The table leaves out what's above it, where banks print the account number
            if ownNumber == nil, let heading = StatementPDF.heading(from: data, password: password) {
                ownNumber = StatementImport.accountNumber(in: heading)
            }
        } catch StatementPDF.Problem.locked {
            lockedPDF = data
            fileName = name
            needsPassword = true
            if password != nil {
                error = "That password is wrong. Try again. Use the password for statements, not your bank login."
                failure = "wrongPassword"
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "This PDF can't be read."
            switch error as? StatementPDF.Problem {
            case .unreadable: failure = "pdfWontOpen"
            case .nothingFound: failure = "nothingFound"
            case .tooLong(let pages): failure = "tooLong(\(pages) pages)"
            case .locked, nil: failure = "pdfError"
            }
        }
    }

    /// Opens a locked PDF with the password the person typed
    func unlock(_ password: String) async {
        guard let lockedPDF else { return }
        await loadPDF(lockedPDF, named: fileName, password: password)
    }

    func load(_ text: String, named name: String) {
        fileName = name
        seenText = text
        if fileKind.isEmpty { fileKind = (name as NSString).pathExtension.lowercased() }
        fileText = text
        ownNumber = StatementImport.accountNumber(in: text)
        fileCurrency = StatementImport.currency(in: text)
        layout = StatementImport.layout(in: text, currency: store.currency, calendar: store.calendar)
        suggested = nil
        // A choice made for an earlier file with the same column names
        let saved = layout.flatMap(remembered)
        if saved == nil, askAI, let layout, let question = layout.question {
            Task { await ask(question, layout: layout, text: text) }
        }
        // Card statements usually list purchases as positive numbers
        var flip = false
        if account?.kind.isLiability == true,
           let raw = try? StatementImport.read(text, currency: store.currency, columns: saved, calendar: store.calendar) {
            flip = raw.filter(\.amount.isPositive).count > raw.count / 2
        }
        if saved != columns { columns = saved }
        if flip != flipSigns { flipSigns = flip } else { parse() }
    }

    private func parse() {
        guard let fileText else { return }
        do {
            let chosen = columns ?? suggested
            rows = try StatementImport.read(fileText, currency: store.currency, flipSigns: flipSigns, columns: chosen,
                                            calendar: store.calendar)
            balances = StatementImport.balances(in: fileText, currency: store.currency, flipSigns: flipSigns, columns: chosen,
                                                calendar: store.calendar)
            balanceCheck = StatementImport.balanceCheck(fileText, currency: store.currency, columns: chosen, calendar: store.calendar)
            error = nil
            needsColumns = false
            failure = nil
            failedRow = nil
        } catch {
            rows = []
            balanceCheck = nil
            matched = [:]
            maybeRecorded = [:]
            targets = [:]
            balances = nil
            // Columns the app couldn't tell apart, or a choice that doesn't read: the person can choose again
            let canChoose = layout != nil && (columns != nil || error as? ImportError == .unrecognisedColumns)
            needsColumns = canChoose
            self.error = canChoose && columns == nil ? nil : (error as? LocalizedError)?.errorDescription ?? "This file can't be read. Choose a CSV or PDF statement from your bank."
            switch error as? ImportError {
            case .empty: failure = "empty"; failedRow = nil
            case .unrecognisedColumns: failure = "unrecognisedColumns"; failedRow = nil
            case .unreadableDate(let row, _): failure = "unreadableDate"; failedRow = row
            case .unreadableAmount(let row, _): failure = "unreadableAmount"; failedRow = row
            case .damaged: failure = "damaged"; failedRow = nil
            case nil: failure = "readError"; failedRow = nil
            }
            if canChoose { failure = "needsColumns(" + (failure ?? "") + ")" }
            if !canChoose { self.fileText = nil }
            return
        }
        let recorded = snapshot.entries(touching: accountId).filter { $0.kind != .openingBalance }.map { record in
            RecordedMovement(entryId: record.id, date: record.date,
                             amount: record.lines.filter { $0.accountId == accountId }
                                .map { Money(minorUnits: $0.minorUnits, currency: $0.currency) }.sum(store.currency),
                             memo: record.memo)
        }
        matched = StatementImport.match(rows, with: recorded, calendar: store.calendar)
        maybeRecorded = StatementImport.possibleMatches(rows, with: recorded, matched: matched, calendar: store.calendar)
        // Doubtful rows wait for the person: left out until they tick or fix them
        fixed = []
        skipped = Set(maybeRecorded.keys).union(rows.filter { $0.needsALook && matched[$0.id] == nil }.map(\.id))
        suggest()
    }

    /// Apple Intelligence answers what the values left open. Its answer is kept only when every row
    /// then reads and, where there's a balance, the amounts still add up to it.
    private func ask(_ question: ColumnQuestion, layout: StatementLayout, text: String) async {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return }
        reading = "Working out the columns…"
        defer { reading = nil }
        guard let answer = try? await MoneyAI.statementColumns(question, layout: layout, partial: layout.guess ?? StatementColumns()),
              answer.isComplete, fileText == text, columns == nil,
              let read = try? StatementImport.read(text, currency: store.currency, columns: answer, calendar: store.calendar),
              read.allSatisfy({ $0.problem == nil })
        else { return }
        if let check = StatementImport.balanceCheck(text, currency: store.currency, columns: answer, calendar: store.calendar),
           Double(check.addUp) < Double(check.rows) * 0.8 { return }
        suggested = answer
        parse()
        #endif
    }

    // MARK: - Remembered columns

    private func columnsKey(_ layout: StatementLayout) -> String {
        let digest = SHA256.hash(data: Data(layout.signature.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "importColumns.\(accountId.uuidString).\(digest)"
    }

    private func remembered(_ layout: StatementLayout) -> StatementColumns? {
        guard let data = UserDefaults.standard.data(forKey: columnsKey(layout)),
              let saved = try? JSONDecoder().decode(StatementColumns.self, from: data),
              saved.isComplete, [saved.date, saved.description, saved.amount, saved.debit, saved.credit, saved.balance]
                .allSatisfy({ ($0 ?? 0) < layout.names.count }) else { return nil }
        return saved
    }

    private func remember(_ columns: StatementColumns?) {
        guard let layout else { return }
        if let columns, columns.isComplete, columns != layout.guess, let data = try? JSONEncoder().encode(columns) {
            UserDefaults.standard.set(data, forKey: columnsKey(layout))
        } else if columns == nil || columns == layout.guess {
            UserDefaults.standard.removeObject(forKey: columnsKey(layout))
        }
    }

    /// A bill it pays, else a transfer naming another account, else the category used last time for that shop
    private func suggest() {
        let history: [(memo: String, categoryId: UUID)] = snapshot.entries().compactMap { record in
            guard let c = record.lines.lazy.compactMap({ self.snapshot.account($0.accountId) }).first(where: { $0.kind.isCategory })
            else { return nil }
            return (record.memo, c.id)
        }
        let others = snapshot.accounts.filter { $0.id != accountId }.map { (id: $0.id, name: $0.name) }
        let loans = snapshot.accounts.filter { $0.kind == .loan && !$0.archived }.map { (id: $0.id, name: $0.name) }
        let ownAccounts = snapshot.accounts.filter {
            $0.id != accountId && [.bank, .savings, .investment, .creditCard].contains($0.kind)
        }
        var next: [Int: Target] = [:]
        var own: Set<Int> = []
        var loanPayments: Set<Int> = []
        var billsTaken: Set<UUID> = []
        for row in inbox {
            if let occ = StatementImport.bill(for: row, occurrences: snapshot.occurrences, items: snapshot.items,
                                              accountId: accountId, calendar: store.calendar),
               !billsTaken.contains(occ.id) {
                billsTaken.insert(occ.id)
                next[row.id] = .bill(occ.id)
            } else if row.amount.isNegative, let id = StatementImport.loan(for: row.description, loans: loans) {
                next[row.id] = .transfer(id)
            } else if row.amount.isNegative, StatementImport.isInstalment(row.description) {
                // Not spending: it pays down a loan the app doesn't know yet
                loanPayments.insert(row.id)
            } else if let id = StatementImport.account(for: row.description, accounts: others) {
                next[row.id] = .transfer(id)
            } else if let numbered = ownAccounts.first(where: { a in
                a.accountNumber.map { StatementImport.longNumbers(row.description).contains($0) } ?? false
            }) {
                next[row.id] = .transfer(numbered.id)
            } else if StatementImport.isOwnAccountTransfer(row.description, ownNumber: ownNumber) {
                // Not spending: it went to another of their accounts. Which one, if there's only one
                if ownAccounts.count == 1 { next[row.id] = .transfer(ownAccounts[0].id) } else { own.insert(row.id) }
            } else if let id = StatementImport.category(for: row.description, history: history),
                      let c = snapshot.account(id), c.kind == (row.amount.isNegative ? .expense : .income), !c.archived,
                      CategoryRules.historyFits(categoryName: c.name, description: row.description, income: !row.amount.isNegative) {
                next[row.id] = .category(id)
            }
        }
        targets = next
        ownTransfers = own
        loanRows = loanPayments
        suggestRest()
    }

    /// Everything else: well-known shops, then Apple Intelligence, then "Other",
    /// so every row arrives with a category the person only has to glance at
    private func suggestRest() {
        suggestTask?.cancel()
        let pending = inbox.filter { targets[$0.id] == nil && !ownTransfers.contains($0.id) && !loanRows.contains($0.id) }
        suggesting = pending.count
        guard !pending.isEmpty else { return }
        // Holds the review only while a suggestion is being worked out, so closing the screen stops it
        suggestTask = Task { [weak self] in
            var memo: [String: UUID] = [:]
            for row in pending {
                guard let self, !Task.isCancelled else { return }
                let income = !row.amount.isNegative
                let key = "\(income)|\(row.description.lowercased())"
                let id: UUID?
                if let known = memo[key] {
                    id = known
                } else {
                    id = try? await CaptureService.category(for: row.description, income: income,
                                                            snapshot: store.snapshot, store: store).id
                    memo[key] = id
                }
                if Task.isCancelled { return }
                if let id, targets[row.id] == nil { targets[row.id] = .category(id) }
                suggesting -= 1
            }
        }
    }

    /// "Maybe already recorded: Carrefour, 6 Nov" for a row that has a lookalike entry
    func lookalike(for row: StatementRow) -> EntryRecord? {
        maybeRecorded[row.id].flatMap { store.entryRecord($0) }
    }

    // MARK: - Choosing

    func toggleAll() {
        skipped = allSelected ? Set(inbox.map(\.id)) : Set(inbox.filter { !canTick($0) }.map(\.id))
    }

    /// One choice for several rows at once
    func put(_ rows: [StatementRow], in categoryId: UUID) {
        for row in rows { targets[row.id] = .category(categoryId) }
    }

    /// Everything a row could be, grouped as the menu shows it
    func options(for row: StatementRow) -> [(String, [Option])] {
        let out = row.amount.isNegative
        var groups: [(String, [Option])] = []
        if out {
            let bills = snapshot.upcomingBills(days: 45).filter { occ in
                snapshot.item(for: occ).map { $0.accountId == nil || $0.accountId == accountId } ?? false
            }
            if !bills.isEmpty {
                groups.append(("Pays a bill", bills.compactMap { occ in
                    snapshot.item(for: occ).map {
                        Option(target: .bill(occ.id),
                               title: "\($0.name) · \(occ.dueDate.formatted(.dateTime.day().month(.abbreviated)))", symbol: "calendar")
                    }
                }))
            }
        }
        let categories = out ? snapshot.expenseCategories : snapshot.incomeCategories
        groups.append((out ? "Spending" : "Income", categories.map { Option(target: .category($0.id), title: $0.name, symbol: $0.icon) }))
        let others = snapshot.accounts.filter { $0.id != accountId && $0.kind != .lent }
        if !others.isEmpty {
            groups.append((out ? "Moved to" : "Moved from", others.map {
                Option(target: .transfer($0.id), title: $0.name, symbol: $0.icon)
            }))
        }
        // Money with friends isn't spending or income: it moves what they owe you, or what you owe them
        let people = snapshot.accounts.filter { $0.id != accountId && $0.kind == .lent && !$0.archived }
        if !people.isEmpty {
            groups.append((out ? "To a person" : "From a person", people.map {
                Option(target: .transfer($0.id), title: $0.name, symbol: $0.icon)
            }))
        }
        return groups
    }

    /// What a row's choice reads as
    func label(for row: StatementRow) -> String? {
        switch targets[row.id] {
        case .category(let id): return snapshot.account(id)?.name
        case .transfer(let id):
            return snapshot.account(id).map {
                $0.kind == .loan ? "Pays \($0.name)" : $0.kind == .lent ? "\(row.amount.isNegative ? "To" : "From") \($0.name)" : "Transfer · \($0.name)"
            }
        case .bill(let occId):
            return snapshot.occurrences.first { $0.id == occId }.flatMap(snapshot.item(for:)).map { "Pays \($0.name)" }
        case nil: return nil
        }
    }

    /// What a row with no choice yet asks for
    func prompt(for row: StatementRow) -> String {
        ownTransfers.contains(row.id) ? "Which of your accounts?" : loanRows.contains(row.id) ? "Which loan?" : "Choose a category"
    }

    // MARK: - Adding

    /// A statement in another currency: its amounts can't be added as this account's money
    var currencyProblem: String? {
        guard let theirs = fileCurrency, let account, theirs != account.currency else { return nil }
        return "This statement is in \(theirs), but \(account.name) is in \(account.currency). The app can't change one currency into another, so these payments can't be added here."
    }

    func add() {
        if let currencyProblem { error = currencyProblem; return }
        let picks = ready.compactMap { row -> LedgerStore.ImportedRow? in
            guard let target = targets[row.id] else { return nil }
            return LedgerStore.ImportedRow(date: row.date, memo: row.description, amount: row.amount, target: target,
                                           key: key(for: row))
        }
        do {
            added = try store.importRows(picks, into: accountId)
            // The statement's rows were already inside a balance added later: start from the statement instead
            if let balances {
                try store.anchorOpening(accountId, statementOpening: balances.opening, firstDay: balances.firstDay)
            }
            for loanId in newLoans {
                let payments = ready.filter { targets[$0.id] == .transfer(loanId) }.map { (date: $0.date, amount: $0.amount.magnitude) }
                try store.startLoan(loanId, payments: payments, paidFrom: accountId)
            }
            newLoans = []
            if let ownNumber, account?.accountNumber == nil { try store.setAccountNumber(accountId, ownNumber) }
            // Pay, a loan or bills it shows, for Home to offer
            try store.saveFindings(StatementInsights.findings(rows, today: snapshot.today, calendar: store.calendar))
        } catch {
            self.error = StoreError.from(error).errorDescription
        }
    }

    /// Money moved to an account of theirs that isn't in the app: it becomes one, kept aside as
    /// savings (not spendable) until they check its balance, and every row naming it goes there
    func addOwnAccount(for row: StatementRow) {
        let number = StatementImport.otherOwnAccount(in: row.description, ownNumber: ownNumber)
            ?? StatementImport.longNumbers(row.description).first { $0 != ownNumber }
        do {
            let known = snapshot.accounts.compactMap { $0.accountNumber.flatMap(AccountNumber.normalized) }
            let record = try store.addAccount(name: number.map { "Account ••\(AccountNumber.shortEnding($0, among: known))" } ?? "Other account", kind: .savings,
                                              balance: .zero(store.currency), openingDate: row.date)
            if let number { try store.setAccountNumber(record.id, number) }
            for r in inbox where ownTransfers.contains(r.id) {
                let same = number.map { StatementImport.longNumbers(r.description).contains($0) } ?? (r.id == row.id)
                if same { targets[r.id] = .transfer(record.id) }
            }
        } catch {
            self.error = StoreError.from(error).errorDescription
        }
    }

    /// Payments to a loan that isn't in the app: it becomes one, named from the bank's reference,
    /// and every instalment with the same reference goes to it. What's owed is asked on Home
    func addLoan(for row: StatementRow) {
        let reference = StatementImport.loanReference(row.description)
        let rows = inbox.filter { r in
            loanRows.contains(r.id) && (reference.map { StatementImport.loanReference(r.description) == $0 } ?? (r.id == row.id))
        }
        do {
            let record = try store.addUnfinishedLoan(name: reference.map { "Loan …\($0.suffix(4))" } ?? "Loan",
                                                     openingDate: rows.map(\.date).min() ?? row.date)
            newLoans.insert(record.id)
            for r in rows { targets[r.id] = .transfer(record.id) }
        } catch {
            self.error = StoreError.from(error).errorDescription
        }
    }

    // MARK: - Balances

    /// Entries the person said to keep although the statement doesn't show them
    private(set) var kept: Set<UUID> = []

    /// The account's entries for the statement's dates that it doesn't show: some not posted yet, some worth a look
    var gaps: StatementGaps? {
        guard let balances, !rows.isEmpty else { return nil }
        let all = snapshot.entries(touching: accountId).filter { $0.kind != .openingBalance }
        // An earlier correction is never a statement row, but one inside these dates may have hidden a mistake
        let records = all.filter { ![.reconciliation, .adjustment].contains($0.kind) }
        let recorded = records.map { record in
            RecordedMovement(entryId: record.id, date: record.date,
                             amount: record.lines.filter { $0.accountId == accountId }
                                .map { Money(minorUnits: $0.minorUnits, currency: $0.currency) }.sum(store.currency),
                             memo: record.memo)
        }
        let onStatement = Set(StatementImport.match(rows, with: recorded, calendar: store.calendar).values)
            .union(StatementImport.possibleMatches(rows, with: recorded, matched: [:], calendar: store.calendar).values)
        let candidates = all.filter { !kept.contains($0.id) }.map { record in
            let card = record.cardHint.map { !$0.hasPrefix("account ") } ?? false
            let size = record.lines.filter { $0.accountId == accountId }
                .map { Money(minorUnits: $0.minorUnits, currency: $0.currency) }.sum(store.currency)
            // Paid by card, it reaches the bank days later, even when the person then called it a loan
            // to someone or a move to another account
            return StatementGaps.Candidate(id: record.id, date: record.date, size: size, automatic: record.sourceRaw != nil,
                                           cardPurchase: size.isNegative && (card || record.source == .applePay))
        }
        return StatementGaps.find(candidates, matched: onStatement, firstDay: balances.firstDay, lastDay: balances.lastDay,
                                  calendar: store.calendar)
    }

    /// What the account holds in entries the statement doesn't show yet
    private func waitingTotal(_ gaps: StatementGaps?) -> Money {
        let ids = Set(gaps?.waiting ?? [])
        return snapshot.entries(touching: accountId).filter { ids.contains($0.id) }
            .flatMap(\.lines).filter { $0.accountId == accountId }
            .map { Money(minorUnits: $0.minorUnits, currency: $0.currency) }.sum(store.currency)
    }

    /// What one entry did to this account, the way the statement would show it: money in positive,
    /// money out negative, whatever kind of entry it is
    func effect(of entryId: UUID) -> Money? {
        guard let record = snapshot.entries(touching: accountId).first(where: { $0.id == entryId }) else { return nil }
        return record.lines.filter { $0.accountId == accountId }
            .map { Money(minorUnits: $0.minorUnits, currency: $0.currency) }.sum(store.currency)
    }

    /// The account's balance today, which includes what isn't on the statement yet
    var balanceToday: Money { snapshot.balance(accountId) }

    /// The app's balance at the end of the statement against the statement's own closing balance,
    /// leaving out what hasn't reached the statement yet
    var closingCheck: ReconciliationCheck? {
        guard let balances, let closing = balances.closing else { return nil }
        let raw = Reconciler.check(ledger: snapshot.ledger, accountId: accountId,
                                   statementDate: snapshot.endOfDay(balances.lastDay), statementBalance: closing)
        let calculated = raw.calculated - waitingTotal(gaps)
        return ReconciliationCheck(accountId: accountId, statementDate: raw.statementDate, calculated: calculated,
                                   statement: closing, difference: closing - calculated, unreconciled: raw.unreconciled)
    }

    /// Starts the account from the statement and, if it still differs, corrects it to the closing balance.
    /// What hasn't reached the statement yet is left out, never corrected away.
    func matchStatement() {
        guard let balances else { return }
        do {
            try store.anchorOpening(accountId, statementOpening: balances.opening, firstDay: balances.firstDay)
            if let closing = balances.closing, closingCheck?.matches == false {
                let gaps = gaps
                try store.reconcile(accountId: accountId, statementDate: snapshot.endOfDay(balances.lastDay),
                                    statementBalance: closing + waitingTotal(gaps), reason: "Matched to the statement",
                                    leavingOut: Set(gaps?.waiting ?? []))
            }
        } catch {
            self.error = StoreError.from(error).errorDescription
        }
    }

    /// The person checked an entry the statement doesn't show and it's right
    func keep(_ entryId: UUID) { kept.insert(entryId) }

    /// An entry the statement doesn't show was a mistake
    func delete(_ entryId: UUID) {
        do { try store.void(entryId, reason: "Deleted while checking a statement") } catch { self.error = StoreError.from(error).errorDescription }
    }

    /// Brings back an entry deleted here by mistake
    func undoDelete(_ entryId: UUID) {
        do { try store.restore(entryId) } catch { self.error = StoreError.from(error).errorDescription }
    }

    /// The statement is for a different account number than the one saved for this account
    var numberMismatch: String? {
        guard let ownNumber, let saved = account?.accountNumber.flatMap(AccountNumber.normalized),
              !AccountNumber.agrees(saved, ownNumber) else { return nil }
        let theirs = AccountNumber.shortEnding(ownNumber, among: [saved])
        let ours = AccountNumber.shortEnding(saved, among: [ownNumber])
        return "This statement is for account ••\(theirs), but \(account?.name ?? "this account") is ••\(ours). Check it's the right account before you add it."
    }

    /// The same row of the same statement always gets the same key, so a
    /// double tap or a second import can't add it twice
    func key(for row: StatementRow) -> UUID {
        let twins = rows.filter { $0.date == row.date && $0.amount == row.amount && $0.description == row.description }
        let ordinal = twins.firstIndex { $0.id == row.id } ?? 0
        let text = "\(accountId)|\(row.date.timeIntervalSince1970)|\(row.amount.minorUnits)|\(row.description)|\(ordinal)"
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
