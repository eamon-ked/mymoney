//
//  RedesignEntry.swift
//  Nokael Money
//
//  Adding and editing an expense, income, transfer or balance correction,
//  the transaction page, and checking entries saved automatically.
//

import SwiftUI
import NokaelCore

extension Redesign {
    /// The one form for adding or editing an entry. Editing fills it with what was recorded and saves a
    /// replacement, so the change shows in the entry's history.
    struct EntryFormView: View {
        @Environment(AppModel.self) private var app
        @State private var kind: FormKind
        let editing: EntryRecord?

        @State private var key = UUID()
        @State private var amount = ""
        @State private var memo = ""
        @State private var notes = ""
        @State private var reason = ""
        @State private var date = Date()
        @State private var accountId: UUID?
        @State private var toAccountId: UUID?
        @State private var categoryId: UUID?
        @State private var repeats = false
        @State private var frequency: Frequency = .monthly(every: 1)
        @State private var paysBill = false
        @State private var problem: String?
        /// A transfer of more than the account holds, waiting for the person to say it's right
        @State private var short: (holds: Money, after: Money)?
        @State private var saving = false
        @State private var confirmFormDelete = false
        @State private var loaded = false
        @State private var categoryTouched = false
        @State private var sentence = ""
        @State private var reading = false
        @State private var readNote: String?
        @State private var splitting = false
        @State private var shares: [ShareRow] = []
        @State private var byCategory = false
        @State private var parts: [PartRow] = []

        /// One category's part of an expense spread over several
        struct PartRow: Identifiable {
            let id = UUID()
            var categoryId: UUID?
            var amount = ""
        }

        /// Someone's part of a split bill: a person already in People, or a new name
        struct ShareRow: Identifiable {
            let id = UUID()
            var personId: UUID?
            var name = ""
            var amount = ""
        }

        init(kind: FormKind) {
            _kind = State(initialValue: kind)
            editing = nil
        }

        init(editing record: EntryRecord, splitting: Bool = false) {
            _splitting = State(initialValue: splitting)
            let kind: FormKind = switch record.kind {
            case .income: .income
            case .transfer: .transfer
            case .adjustment, .reconciliation: .adjustment
            default: .expense
            }
            _kind = State(initialValue: kind)
            editing = record
        }

        private var addKind: AddKind {
            switch kind {
            case .income: .income
            case .transfer: .transfer
            case .adjustment: .adjustment
            default: .expense
            }
        }

        private var money: Money? { app.parse(amount) }
        private var fromAccounts: [Account] { app.accounts.filter { $0.kind != .lent } }
        /// An expense can also be one a friend paid for you
        private var payers: [Account] { kind == .expense ? fromAccounts + app.lent : fromAccounts }
        private var friendPaid: Bool { kind == .expense && app.account(accountId)?.kind == .lent }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                if editing == nil && kind != .adjustment {
                    Pills(options: ["Expense", "Income", "Transfer"], selection: Binding(
                        get: { kind == .income ? "Income" : kind == .transfer ? "Transfer" : "Expense" },
                        set: { kind = $0 == "Income" ? .income : $0 == "Transfer" ? .transfer : .expense; categoryId = nil; defaultCategory() }))
                }
                if editing == nil && kind != .adjustment {
                    describe
                    PasteBankMessage()
                }
                AmountBox(label: kind == .adjustment ? "What the account really holds, in \(app.currency)" : "Amount in \(app.currency)",
                          text: $amount)
                if kind != .transfer && kind != .adjustment {
                    Field(label: kind == .income ? "Where did it come from?" : "What was it for?") {
                        TextField(kind == .income ? "e.g. Monthly salary" : "e.g. Coffee with a friend", text: $memo)
                            .accessibilityIdentifier("memoField")
                            .onChange(of: memo) { suggestFromHistory() }
                    }
                }
                if kind == .income, editing == nil, let salary = PaydayPlan.salaryItem(app.snapshot) {
                    Button { app.open(.payday) } label: {
                        Label("Is this your \(app.hidesDetails ? "salary" : salary.name.lowercased())? Use Payday", systemImage: "arrow.down.left")
                            .rdText(.captionStrong).foregroundStyle(Theme.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("useSavedSalary")
                }
                AccountChoice(label: kind == .transfer ? "From account" : kind == .income ? "Paid into" : kind == .adjustment ? "Account" : "Paid from",
                              selection: $accountId, accounts: payers)
                if friendPaid {
                    Redesign.explainer("\(app.accountLabel(accountId)) paid. It counts as your spending, and you'll owe them this amount.")
                }
                if kind == .expense && !friendPaid { split }
                if kind == .transfer {
                    AccountChoice(label: "To account", selection: $toAccountId, accounts: app.accounts.filter { $0.id != accountId })
                    Redesign.explainer(transferMeaning + " This is saved in the app only. No bank transfer is made.")
                } else if kind == .adjustment {
                    if let id = accountId, let target = money {
                        let current = app.snapshot.balance(id)
                        DetailCard {
                            DetailRow(label: "In the app now", value: app.money(current))
                            DetailRow(label: "Change", value: (target.minorUnits >= current.minorUnits ? "+" : "−") + " " + app.money((target - current).magnitude))
                        }
                    }
                    Field(label: "Reason (needed)") { TextField("e.g. Bank fee I missed", text: $reason) }
                    Redesign.explainer("For corrections only. To check against a bank statement, open the account and choose Check the balance.")
                } else {
                    if !(kind == .expense && byCategory) {
                        CategoryChoice(label: "Category", selection: Binding(get: { categoryId }, set: { categoryId = $0; categoryTouched = true }),
                                       categories: kind == .income ? app.snapshot.incomeCategories.filter { !$0.archived } : app.expenseChoices())
                    }
                    if kind == .expense && !friendPaid { categorySplit }
                }
                Field(label: kind == .adjustment ? "As of" : "Date") {
                    DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                }
                billToggle
                if kind != .adjustment {
                    Field(label: "Note (optional)") { TextField("A little context, if you'd like", text: $notes) }
                }
                if editing == nil && (kind == .expense || kind == .income) {
                    ToggleRow(title: "Repeats", detail: repeats ? "Added to your regular \(kind == .income ? "income" : "bills") from the next date." : nil,
                              isOn: $repeats)
                        .accessibilityIdentifier("Repeats")
                    if repeats {
                        Field(label: "How often") { Choice(value: $frequency, options: Redesign.frequencies) { $0.label } }
                    }
                }
                Problem(text: problem)
                Button(action: submit) {
                    Text(saving ? "Saving…" : editing != nil ? "Save changes" : kind == .transfer ? "Add a transfer" : kind == .adjustment ? "Correct balance" : "Save")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(saving)
                .accessibilityIdentifier("saveEntry")
                if let editing {
                    Button(role: .destructive) { confirmFormDelete = true } label: { Text("Delete").foregroundStyle(Theme.destructive) }
                        .buttonStyle(QuietButtonStyle())
                        .confirmationDialog("Delete this item?", isPresented: $confirmFormDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { delete(editing) }
                            Button("Cancel", role: .cancel) {}
                        } message: { Text("Your balances go back. You can bring it back from Recently deleted.") }
                }
            }
            .onAppear(perform: load)
            .alert("More than \(app.accountLabel(accountId)) has", isPresented: Binding(get: { short != nil }, set: { if !$0 { short = nil } })) {
                Button("Move it anyway") { short = nil; submit(allowingShort: true) }
                    .accessibilityIdentifier("moveAnyway")
                Button("Cancel", role: .cancel) { short = nil }
            } message: {
                if let short {
                    Text(private: "The app shows \(app.money(short.holds)) in \(app.accountLabel(accountId)), so this leaves \(app.money(short.after)). If money came in that the app doesn't know about, move it anyway or add that money first.")
                }
            }
        }

        // MARK: Describe it

        @ViewBuilder private var describe: some View {
            if AppleIntelligence.isReady {
                // Free includes a few uses a month; the note stays to say how many are left
                if app.isPlus || FreeAllowance.describe.left > 0 || readNote != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            IntelligenceMark(size: 22)
                            TextField("Describe it: lunch 45 yesterday", text: $sentence, axis: .vertical)
                                .lineLimit(1...3).rdText(.body).submitLabel(.done)
                                .onSubmit { Task { await read() } }
                                .accessibilityIdentifier("describeField")
                            if reading { ProgressView() } else {
                                Button { Task { await read() } } label: { Image(systemName: "arrow.right.circle") }
                                    .disabled(sentence.trimmingCharacters(in: .whitespaces).isEmpty)
                                    .accessibilityLabel("Fill in from description")
                            }
                        }
                        if let readNote { Text(readNote).rdText(.caption).foregroundStyle(Theme.muted) }
                    }
                    .padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
                } else {
                    Button { app.open(.paywall(.appleIntelligence)) } label: {
                        HStack(spacing: 8) {
                            IntelligenceMark(size: 22)
                            Text("Describe it in a sentence").rdText(.detail)
                            PlusTag()
                            Spacer()
                        }
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        private func read() async {
            let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !reading else { return }
            // A salary is already set up: use it rather than a guessed amount
            if PaydayPlan.mentionsSalary(text), PaydayPlan.salaryItem(app.snapshot) != nil {
                app.open(.payday)
                return
            }
            if !app.isPlus && FreeAllowance.describe.left == 0 { app.open(.paywall(.appleIntelligence)); return }
            #if canImport(FoundationModels)
            guard #available(iOS 26.0, *) else { return }
            reading = true
            readNote = nil
            defer { reading = false }
            do {
                var draft = try await MoneyAI.draft(from: text, categories: app.snapshot.expenseCategories.map(\.name),
                                                    income: app.snapshot.incomeCategories.map(\.name),
                                                    accounts: fromAccounts.map(\.name), today: Date(),
                                                    currency: app.snapshot.currency)
                // Only an amount that was actually said; the model sometimes invents one
                if !text.contains(where: \.isNumber) { draft.amount = nil }
                fill(draft)
                readNote = "Filled in below. Check it, then save."
                if !app.isPlus {
                    FreeAllowance.describe.spend()
                    readNote = "Filled in below. Check it, then save. " + FreeAllowance.describe.leftText("use") + "."
                }
            } catch {
                readNote = AppleIntelligence.message(for: error)
            }
            #endif
        }

        private func fill(_ draft: DraftEntry) {
            kind = draft.kind == .income ? .income : draft.kind == .transfer ? .transfer : .expense
            func named(_ name: String?, in list: [(UUID, String)]) -> UUID? {
                guard let name = name?.lowercased(), !name.isEmpty else { return nil }
                return list.first { $0.1.lowercased() == name }?.0
            }
            if let value = draft.amount { amount = MoneyFormat.editable(Money(value, currency: app.currency)) }
            let categories = (kind == .income ? app.snapshot.incomeCategories : app.snapshot.expenseCategories).map { ($0.id, $0.name) }
            if let id = named(draft.category, in: categories) { categoryId = id; categoryTouched = true }
            if !draft.memo.isEmpty { memo = draft.memo }
            let accounts = fromAccounts.map { ($0.id, $0.name) }
            if let id = named(draft.account, in: accounts) { accountId = id }
            if kind == .transfer, let id = named(draft.toAccount, in: accounts.filter { $0.0 != accountId }) { toAccountId = id }
            date = app.calendar.date(byAdding: .day, value: -draft.daysAgo, to: Date()) ?? Date()
        }

        // MARK: Bills

        /// The unpaid bill this money could be, from what's filled in so far
        private var candidate: (occurrence: Occurrence, item: PlannedItem, isPartial: Bool)? {
            guard kind == .expense || kind == .transfer, editing?.occurrenceId == nil,
                  let money, money.isPositive, let accountId else { return nil }
            let to = app.record(toAccountId)
            if kind == .transfer && to?.kind.isLiability != true { return nil }
            let payment = BillPayment(date: date, amount: money, fromAccountId: accountId,
                                      categoryId: kind == .expense ? categoryId : nil,
                                      debtId: kind == .transfer ? to?.id : nil, memo: memo)
            let dismissed = Set(editing?.dismissedOccurrenceIds ?? [])
            return app.snapshot.billCandidates(for: payment).first { !dismissed.contains($0.occurrence.id) }
        }

        @ViewBuilder private var billToggle: some View {
            if let bill = candidate {
                ToggleRow(title: bill.isPartial ? "Part of \(app.hidesDetails ? "a bill" : bill.item.name)" : "This pays \(app.hidesDetails ? "a bill" : bill.item.name)",
                          detail: "\(app.money(bill.occurrence.remaining)) due \(app.day(bill.occurrence.dueDate)). Turn on if it's the bill, so it isn't counted twice.",
                          isOn: $paysBill)
                    .accessibilityIdentifier("paysBill")
            }
        }

        // MARK: Splitting

        /// Part of a bill others will pay back: their shares become what they owe you; only your share is spending
        /// One payment spread over several categories, e.g. groceries and household at the same shop
        @ViewBuilder private var categorySplit: some View {
            ToggleRow(title: "Split across categories", detail: byCategory ? nil : "One payment, counted in more than one category.",
                      isOn: Binding(get: { byCategory }, set: { on in
                          withAnimation(.snappy) {
                              byCategory = on
                              if on && parts.isEmpty { parts = [PartRow(categoryId: categoryId, amount: amount), PartRow()] }
                              if !on, let first = parts.first?.categoryId { categoryId = first }
                          }
                      }))
                .accessibilityIdentifier("categorySplitToggle")
            if byCategory {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach($parts) { $row in
                        HStack(alignment: .center, spacing: 10) {
                            Choice(value: $row.categoryId, options: [nil] + app.expenseChoices().map { Optional($0.id) }) { id in
                                id.map { app.accountLabel($0) } ?? "Choose a category"
                            }
                            Spacer(minLength: 0)
                            TextField("0", text: $row.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                .frame(width: 96).accessibilityIdentifier("partAmount")
                            Button { withAnimation(.snappy) { parts.removeAll { $0.id == row.id }; if parts.count < 2 { byCategory = false; categoryId = parts.first?.categoryId ?? categoryId } } } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove")
                        }
                        Redesign.hairline
                    }
                    Button("Add category") { withAnimation(.snappy) { parts.append(PartRow()) } }
                        .rdText(.captionStrong).foregroundStyle(Theme.primary).buttonStyle(.plain)
                        .accessibilityIdentifier("addPart")
                    if let left = leftToPlace {
                        Text(private: left.isZero ? "All placed." : left.isPositive ? "\(app.money(left)) still to place." : "\(app.money(left.magnitude)) too much.")
                            .rdText(.caption).foregroundStyle(left.isZero ? Theme.muted : Theme.destructive)
                    }
                }
                .rdPanel(padding: 14)
            }
        }

        /// Your share of the amount less what the category parts already cover
        private var leftToPlace: Money? {
            guard let total = splitting ? myShare : money else { return nil }
            return total - parts.compactMap { app.parse($0.amount) }.sum(app.currency)
        }

        @ViewBuilder private var split: some View {
            ToggleRow(title: "Split with others", detail: splitting ? nil : "Others will pay you back their part.",
                      isOn: Binding(get: { splitting }, set: { on in
                          withAnimation(.snappy) {
                              splitting = on
                              if on && shares.isEmpty { shares = [ShareRow(personId: app.lent.first?.id)] }
                          }
                      }))
                .accessibilityIdentifier("splitToggle")
            if splitting {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach($shares) { $row in
                        HStack(alignment: .bottom, spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                Choice(value: $row.personId, options: app.lent.map { Optional($0.id) } + [nil]) { id in
                                    id.map { app.accountLabel($0) } ?? "Someone new"
                                }
                                if row.personId == nil {
                                    TextField("Their name", text: $row.name).accessibilityIdentifier("shareName")
                                }
                            }
                            TextField("0", text: $row.amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                .frame(width: 96).accessibilityIdentifier("shareAmount")
                            Button { withAnimation(.snappy) { shares.removeAll { $0.id == row.id }; if shares.isEmpty { splitting = false } } } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove")
                        }
                        Redesign.hairline
                    }
                    HStack {
                        Button("Add person") { withAnimation(.snappy) { shares.append(ShareRow()) } }
                            .accessibilityIdentifier("addShare")
                        Spacer()
                        Button("Split evenly", action: splitEvenly).accessibilityIdentifier("splitEvenly")
                    }
                    .rdText(.captionStrong).foregroundStyle(Theme.primary).buttonStyle(.plain)
                    if let mine = myShare {
                        Text(private: "Your share \(app.money(mine)). Only this counts as spending.")
                            .rdText(.caption).foregroundStyle(mine.isPositive ? Theme.muted : Theme.destructive)
                    }
                }
                .rdPanel(padding: 14)
            }
        }

        private var myShare: Money? {
            guard let total = money else { return nil }
            return total - shares.compactMap { app.parse($0.amount) }.sum(total.currency)
        }

        /// The total shared between you and everyone listed; any odd cent stays with you
        private func splitEvenly() {
            guard let total = money, total.isPositive, !shares.isEmpty else { problem = "Enter the amount first."; return }
            let each = total.minorUnits / Int64(shares.count + 1)
            for i in shares.indices { shares[i].amount = MoneyFormat.editable(Money(minorUnits: each, currency: total.currency)) }
        }

        /// People's shares, opening an account for anyone new; throws a message for the form
        private func resolvedShares() throws -> [(personId: UUID, amount: Money)] {
            guard kind == .expense, splitting, !friendPaid else { return [] }
            return try shares.compactMap { row in
                guard !row.amount.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                guard let value = app.parse(row.amount), value.isPositive else { throw StoreError.invalid("Enter each person's share as a number.") }
                if let id = row.personId { return (id, value) }
                let name = row.name.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { throw StoreError.invalid("Add a name for each person.") }
                return (try app.store.lentAccount(named: name).id, value)
            }
        }

        /// What this particular move does, since it depends on the two accounts
        private var transferMeaning: String {
            let s = app.snapshot
            guard let from = s.account(accountId), let to = s.account(toAccountId) else {
                return "A transfer is money between your own accounts. Paying a card or loan, or money lent and paid back, counts too."
            }
            if to.kind.isLiability { return "This pays down \(to.name). The amount going towards your debt lowers your money and what you owe equally, so your total after debts stays the same. Interest and fees count as spending." }
            if from.kind.isLiability { return "This borrows from \(from.name): your money goes up and so does what you owe." }
            if from.spendable && !to.spendable { return "Safe to spend goes down, because \(to.name) isn't counted as spendable. Your total stays the same." }
            if !from.spendable && to.spendable { return "Safe to spend goes up, because \(to.name) is spendable. Your total stays the same." }
            return "Money moves between your own accounts. Your total and Safe to spend stay the same."
        }

        // MARK: Loading and suggestions

        private func load() {
            guard !loaded else { return }
            loaded = true
            if let editing {
                let entry = editing.entry
                let s = app.snapshot
                if kind == .adjustment {
                    let line = entry.lines.first { s.account($0.accountId)?.kind.isBalanceSheet == true }
                    accountId = line?.accountId
                    // What the account held once corrected, on the correction's own day, and the reason given then
                    amount = accountId.map { MoneyFormat.editable(s.ledger.balance(of: $0, asOf: entry.date)) } ?? ""
                    reason = entry.memo
                } else {
                    amount = MoneyFormat.editable(entry.lines.filter { $0.amount.isPositive }.map(\.amount).sum(app.currency))
                    let sheet = entry.lines.filter { s.account($0.accountId)?.kind.isBalanceSheet == true }
                    categoryId = entry.lines.first { s.account($0.accountId)?.kind.isCategory == true }?.accountId
                    let categoryLines = entry.lines.filter { s.account($0.accountId)?.kind == .expense && $0.amount.isPositive }
                    if kind == .expense && categoryLines.count > 1 {
                        parts = categoryLines.map { PartRow(categoryId: $0.accountId, amount: MoneyFormat.editable($0.amount)) }
                        byCategory = true
                    }
                    if kind == .transfer {
                        accountId = sheet.first { $0.amount.isNegative }?.accountId
                        toAccountId = sheet.first { $0.amount.isPositive }?.accountId
                    } else {
                        // A split bill: your account paid, and people's lines are what they owe back
                        let people = sheet.filter { s.account($0.accountId)?.kind == .lent && $0.amount.isPositive }
                        accountId = sheet.first { !people.map(\.accountId).contains($0.accountId) }?.accountId
                        if kind == .expense && !people.isEmpty {
                            shares = people.map { ShareRow(personId: $0.accountId, amount: MoneyFormat.editable($0.amount)) }
                            splitting = true
                        }
                        if splitting && shares.isEmpty { shares = [ShareRow(personId: app.lent.first?.id)] }
                    }
                }
                memo = editing.memo
                notes = editing.notes
                date = editing.date
                categoryTouched = true
            } else {
                let last = app.store.settings.lastUsedAccountId
                accountId = fromAccounts.first { $0.id == last }?.id ?? fromAccounts.first { $0.kind == .bank || $0.kind == .cash }?.id
                    ?? fromAccounts.first?.id
                if let draft = app.draft {
                    app.draft = nil
                    fill(draft)
                }
                defaultCategory()
                #if DEBUG
                // Test helper: -describe "Lunch 45 at Shake Shack yesterday"
                if let text = UserDefaults.standard.string(forKey: "describe") {
                    sentence = text
                    Task { await read() }
                }
                #endif
            }
        }

        /// Income starts on the first income category; spending waits to be chosen or suggested
        private func defaultCategory() {
            if kind == .income, categoryId == nil { categoryId = app.snapshot.incomeCategories.first { !$0.archived }?.id }
        }

        /// Same description as before → same category as last time
        private func suggestFromHistory() {
            guard editing == nil, !categoryTouched else { return }
            let needle = memo.trimmingCharacters(in: .whitespaces).lowercased()
            guard needle.count >= 3 else { return }
            let wanted: AccountKind = kind == .income ? .income : .expense
            let s = app.snapshot
            guard let match = s.entryRecords.first(where: { $0.status == .posted && $0.memo.lowercased().hasPrefix(needle) }),
                  let line = match.lines.first(where: { s.account($0.accountId)?.kind == wanted }) else { return }
            categoryId = line.accountId
        }

        // MARK: Saving

        private func submit() { submit(allowingShort: false) }

        private func submit(allowingShort: Bool) {
            problem = nil
            var form = EntryForm(kind: addKind, amount: money, accountId: accountId, toAccountId: toAccountId, categoryId: categoryId,
                                 memo: memo, notes: kind == .adjustment ? "" : notes, date: date, reason: reason,
                                 repeats: editing == nil && repeats, frequency: frequency,
                                 occurrenceId: paysBill ? candidate?.occurrence.id : (editing?.occurrenceId), key: key)
            do { _ = try form.checkedAmount() } catch { problem = error.localizedDescription; return }
            if splitting && !friendPaid, let mine = myShare, !mine.isPositive {
                problem = "Others' shares must be less than the total. To lend it all, use I lent someone money."; return
            }
            guard !saving else { return }
            do { form.shares = try resolvedShares() } catch { problem = error.localizedDescription; return }
            if kind == .expense && byCategory && !friendPaid {
                var split: [(categoryId: UUID, amount: Money)] = []
                for row in parts {
                    guard let id = row.categoryId else { problem = "Choose a category for each part."; return }
                    guard let value = app.parse(row.amount), value.isPositive else { problem = "Enter an amount for each category."; return }
                    split.append((id, value))
                }
                if let left = leftToPlace, !left.isZero {
                    problem = left.isPositive ? "\(app.money(left)) still needs a category." : "The categories add up to more than the amount."; return
                }
                form.parts = split
                form.categoryId = split.first?.categoryId
            }
            if !allowingShort, let shortfall = form.shortfall(in: app.snapshot, replacing: editing?.id) {
                short = shortfall; return
            }
            saving = true
            problem = app.save(form, replacing: editing?.id)
            if problem != nil { saving = false }
        }

        private func delete(_ record: EntryRecord) {
            problem = app.attempt("Item deleted.", undo: { [store = app.store] in try store.restore(record.id) }) {
                try app.store.void(record.id)
            }
        }
    }
}

// MARK: - Transaction page

extension Redesign {
    struct TransactionPage: View {
        let t: Transaction
        @Environment(AppModel.self) private var app
        @State private var problem: String?
        @State private var askingName = false
        @State private var personName = ""
        @State private var confirmDelete = false
        @State private var confirmRestore = false

        var body: some View {
            let record = app.entry(t.id)
            HStack(spacing: 12) {
                IconBox(app.icon(of: t))
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name(of: t)).rdText(.cardTitle).strikethrough(t.voided)
                    Text(t.voided ? (t.removal?.tag ?? "Deleted") : t.typeName + (t.source.map { " · from \($0)" } ?? "")).rdText(.detail).foregroundStyle(Theme.muted)
                }
            }
            Text(private: (t.flow == .in ? "+" : t.flow == .out ? "−" : "") + app.money(t.amount))
                .rdText(.display)
                .foregroundStyle(t.flow == .in ? Theme.primary : Theme.foreground)
                .strikethrough(t.voided)
                .padding(.vertical, 28)

            if let record, let parts = app.store.debtPaymentParts(record) {
                DetailCard {
                    DetailRow(label: "Date", value: app.fullDay(t.date))
                    DetailRow(label: "From", value: app.accountLabel(parts.funding.id))
                    DetailRow(label: "Came off \(app.accountLabel(parts.debt.id))", value: app.money(parts.principal))
                    DetailRow(label: "Interest", value: app.money(parts.interest))
                    if parts.fees.isPositive { DetailRow(label: "Fees", value: app.money(parts.fees)) }
                    DetailRow(label: "You owe now", value: app.money(app.snapshot.owed(parts.debt.id)))
                }
            } else {
                DetailCard {
                    DetailRow(label: "Date", value: app.fullDay(t.date))
                    let paidByFriend = app.account(t.accountId)?.kind == .lent && t.kind == .expense
                    DetailRow(label: t.kind == .transfer ? "From" : paidByFriend ? "Paid by" : "Account", value: app.accountLabel(t.accountId))
                    if t.kind == .transfer { DetailRow(label: "To", value: app.accountLabel(t.destinationId)) }
                    else { DetailRow(label: "Category", value: app.category(of: t)) }
                    if let record, t.kind == .expense {
                        // A split bill: your share is the spending, the rest is owed back
                        let lines = record.entry.lines
                        let people = lines.filter { app.record($0.accountId)?.kind == .lent && $0.amount.isPositive }
                        if !people.isEmpty, let mine = lines.first(where: { app.record($0.accountId)?.kind == .expense }) {
                            DetailRow(label: "Your share", value: app.money(mine.amount))
                            ForEach(people, id: \.accountId) { line in
                                DetailRow(label: "\(app.accountLabel(line.accountId)) owes", value: app.money(line.amount))
                            }
                        }
                    }
                }
            }
            if t.kind == .transfer {
                Redesign.footnote("Between your own accounts. Not counted as income or spending.").padding(.top, 16)
            }

            if let record, record.needsReview, !t.voided { review(record) }
            else if let record, !t.voided { linkOffer(record).padding(.top, 16) }
            if let record, !t.voided { messages(record) }

            if let occ = t.occurrenceId, let bill = app.bill(occ) {
                Button { app.open(.bill(bill.id)) } label: {
                    HStack {
                        Label("Pays \(app.name(of: bill))", systemImage: "link")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .rdText(.detail).foregroundStyle(Theme.primary)
                    .padding(16)
                    .background(Theme.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
                Button("Unlink from \(app.name(of: bill))") {
                    problem = app.attempt("Unlinked. The bill counts as unpaid again.", closing: false) { try app.store.unlink(entryId: t.id) }
                }
                .rdText(.detail).foregroundStyle(Theme.primary).frame(minHeight: 44)
            }

            Text("Note").rdText(.detail).foregroundStyle(Theme.muted).padding(.top, 24).padding(.bottom, 4)
            Text(app.note(of: t)).rdText(.body).padding(.bottom, 24)

            if let record, t.voided { removed(record) }
            if let record, !t.voided {
                VStack(spacing: 12) {
                    if record.kind == .transfer, record.source != nil, let was = record.replacesId,
                       app.store.entryRecord(was)?.status == .void {
                        Button(unpairTitle(record)) {
                            var halves: [UUID] = []
                            problem = app.attempt("Back to the two items it was made from.",
                                                  undo: { try app.store.repairTransfer(record.id, halves: halves) }) {
                                halves = try app.store.unpairTransfer(record.id)
                            }
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("unpairTransfer")
                    }
                    if [.expense, .income, .transfer, .adjustment, .reconciliation, .debtPayment, .openingBalance].contains(record.kind) {
                        Button("Edit details") { edit(record) }.buttonStyle(PrimaryButtonStyle())
                            .accessibilityLabel("Edit")
                    }
                    more(record)
                    Button { confirmDelete = true } label: { Text("Delete").foregroundStyle(Theme.destructive) }
                        .buttonStyle(QuietButtonStyle())
                        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            // Saved twice? Joining keeps the details of both and counts it once
                            let own = record.lines.first { app.record($0.accountId).map { $0.kind.isBalanceSheet && $0.kind != .lent } ?? false }?.accountId
                            ForEach(app.store.mergeCandidates(for: record)) { other in
                                Button("Same as \(twinLabel(other, own: own)), join them") { join(record, with: other, own: own) }
                            }
                            Button("Delete", role: .destructive) {
                                problem = app.attempt("Item deleted.", undo: { [store = app.store] in try store.restore(record.id) }) {
                                    try app.store.void(record.id)
                                }
                            }
                        } message: { Text("Your balances go back. You can bring it back from Recently deleted.") }
                }
            }
            Problem(text: problem).padding(.top, 12)
            if let record { history(record) }
        }

        /// Why a voided entry no longer counts, what it's counted in now, and a careful way back
        @ViewBuilder private func removed(_ record: EntryRecord) -> some View {
            let removal = t.removal ?? .deleted(reason: nil)
            VStack(alignment: .leading, spacing: 12) {
                switch removal {
                case .merged:
                    Text("This duplicate was combined with the one below. It's counted once, there.").rdText(.detail)
                case .joinedIntoMove:
                    Text("This was one side of a move between your accounts. It's counted in the move below.").rdText(.detail)
                case .changed:
                    Text("This was changed. The changed one below is what counts.").rdText(.detail)
                case .reversed:
                    Text("The bank reversed this charge, so it doesn't count.").rdText(.detail)
                case .undone:
                    Text("This change was undone, so the item before it counts again.").rdText(.detail)
                case .deleted(let reason):
                    Text("Deleted. Your balances don't count it.").rdText(.detail)
                    if let reason, !reason.isEmpty, !app.hidesDetails {
                        Text(private: "Reason: \(reason)").rdText(.caption).foregroundStyle(Theme.muted)
                    }
                }
                if let linked = removal.linked {
                    if let other = app.transaction(linked) {
                        TransactionRow(t: other, showsAccount: true).rdPanel(padding: 10)
                            .accessibilityIdentifier("linkedEntry")
                    } else {
                        Text("The one it was counted in has been deleted since.").rdText(.caption).foregroundStyle(Theme.muted)
                    }
                }
                switch removal {
                case .deleted, .reversed:
                    Button("Restore") { confirmRestore = true }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("restoreEntry")
                case .merged:
                    Button("These were two payments") { confirmRestore = true }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("restoreEntry")
                case .joinedIntoMove:
                    Text("If it wasn't a move, open the move and tap Not a move between my accounts.")
                        .rdText(.caption).foregroundStyle(Theme.muted)
                case .changed, .undone:
                    EmptyView()
                }
            }
            .padding(.bottom, 24)
            .confirmationDialog(restoreTitle(removal), isPresented: $confirmRestore, titleVisibility: .visible) {
                Button(removal.tag == "Merged" ? "Count both" : "Restore") {
                    problem = app.attempt("Restored.", closing: false, undo: { try app.store.void(record.id) }) {
                        try app.store.restore(record.id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(removal.tag == "Merged"
                     ? "This payment will count again. Only do this if you really paid twice."
                     : "It will count in \(app.accountLabel(t.accountId)) again, as it did before.")
            }
        }

        private func restoreTitle(_ removal: LedgerStore.Removal) -> String {
            removal.tag == "Merged" ? "Count this payment twice?" : "Bring this back?"
        }

        /// What undoing a joined entry means. Money lent to a person isn't a move between your own
        /// accounts, so the button says whose loan it undoes rather than inviting the wrong tap.
        private func unpairTitle(_ record: EntryRecord) -> String {
            guard let line = record.lines.first(where: { app.record($0.accountId)?.kind == .lent }) else {
                return "Not a move between my accounts"
            }
            let name = app.accountLabel(line.accountId)
            return line.minorUnits > 0 ? "Not money lent to \(name)" : "Not money from \(name)"
        }

        private func edit(_ record: EntryRecord) {
            switch record.kind {
            case .debtPayment: app.open(.editDebtPayment(record.id))
            case .openingBalance:
                if let id = record.lines.first(where: { app.record($0.accountId)?.kind.isBalanceSheet == true })?.accountId {
                    app.open(.startingAmount(id))
                }
            default: app.open(.editEntry(record.id))
            }
        }

        private func review(_ record: EntryRecord) -> some View {
            return VStack(alignment: .leading, spacing: 10) {
                Text("Check this item").rdText(.detailStrong)
                if let reason = record.reviewReason { Text(reason).rdText(.detail) }
                if let other = app.store.captureTraces(forEntry: record.id).compactMap(\.maybeSameAs).first,
                   app.store.entryRecord(other)?.status == .posted {
                    HStack(spacing: 12) {
                        Button("Same payment") {
                            var merged: LedgerStore.Merge?
                            problem = app.attempt("Joined. It's counted once.", undo: { [store = app.store] in if let merged { try store.undoMerge(merged) } }) {
                                merged = try CaptureService.confirmSame(record.id, as: other, in: app.store)
                            }
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("samePayment")
                        Button("Separate payments") {
                            problem = app.attempt("Kept as two payments.", closing: false) {
                                try CaptureService.keepSeparate(record.id, in: app.store)
                            }
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("separatePayments")
                    }
                }
                Redesign.footnote("Saved automatically\(t.source.map { " from \($0)" } ?? ""). If the category or account is wrong, tap Edit details.")
                Button { problem = app.attempt("Marked as checked.") { try app.store.markReviewed(record.id) } } label: {
                    Label("Looks right", systemImage: "checkmark.circle")
                }
                .buttonStyle(QuietButtonStyle())
                if unknownNumber(record) != nil { accountAnswer(record) } else { linkOffer(record) }
            }
            .rdPanel()
            .padding(.top, 16)
        }

        /// The account or card digits a bank message showed, when nobody has said whose they are yet
        private func unknownNumber(_ record: EntryRecord) -> (hint: String, label: String, isAccount: Bool)? {
            guard let hint = record.cardHint, app.store.linkedAccount(forCard: hint) == nil else { return nil }
            let isAccount = hint.hasPrefix("account ")
            if isAccount {
                let digits = String(hint.dropFirst(8))
                guard app.store.accountMatching(digits: digits) == nil else { return nil }
                return (hint, "••\(digits)", true)
            }
            guard record.reviewReason?.contains(hint) == true else { return nil }
            return (hint, hint.count == 4 && hint.allSatisfy(\.isNumber) ? "Card ••\(hint)" : hint, false)
        }

        /// "••810001 is:" and the person's accounts: one tap says whose it is, for this and later messages
        @ViewBuilder private func accountAnswer(_ record: EntryRecord) -> some View {
            if let number = unknownNumber(record) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(number.isAccount ? "\(number.label) is:" : "\(number.label) is on:").rdText(.detailStrong)
                        .padding(.top, 4)
                    ForEach(number.isAccount ? app.moneyAccounts : app.accounts.filter { $0.kind.holdsMoney || $0.kind == .creditCard }) { account in
                        Button { answer(record, number: number, account: account.id) } label: {
                            Text(app.accountLabel(account.id)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("numberIs-\(app.accountLabel(account.id))")
                    }
                    if number.isAccount {
                        Button("Add an account…") {
                            app.open(.newAccount(loan: false, number: String(number.hint.dropFirst(8))))
                        }
                        .rdText(.detail).foregroundStyle(Theme.primary).frame(minHeight: 44)
                        .accessibilityIdentifier("numberIsNew")
                    }
                }
            }
        }

        private func answer(_ record: EntryRecord, number: (hint: String, label: String, isAccount: Bool), account: UUID) {
            problem = app.attempt("Done. \(number.label) is \(app.accountLabel(account)), for this and later messages.") {
                try app.store.linkCard(number.hint, to: account)
            }
        }

        /// The bank messages that made or joined this entry: what each said, and a way to make a joined one
        /// its own payment again. Never the message itself.
        @ViewBuilder private func messages(_ record: EntryRecord) -> some View {
            let traces = app.store.captureTraces(forEntry: record.id).filter { $0.source == .sms }
            if traces.count > 1 || traces.contains(where: { $0.joined == true }) {
                let hidden = app.hidesAmounts || app.hidesDetails
                VStack(alignment: .leading, spacing: 12) {
                    Text("From \(traces.count) bank messages").rdText(.detailStrong)
                    ForEach(traces) { trace in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(trace.date.formatted(date: .abbreviated, time: .shortened)).rdText(.caption).foregroundStyle(Theme.muted)
                            Text(private: hidden ? "Amounts hidden." : trace.steps.first { $0.title == CaptureTrace.readTitle }?.detail ?? "")
                                .rdText(.detail).fixedSize(horizontal: false, vertical: true)
                            if trace.joined == true {
                                Button("This was a separate payment") { separate(trace) }
                                    .rdText(.detail).foregroundStyle(Theme.primary).frame(minHeight: 44)
                                    .accessibilityIdentifier("separatePayment")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rdPanel()
                .padding(.top, 16)
            }
        }

        private func separate(_ trace: CaptureTrace) {
            Task {
                do {
                    let id = try await CaptureService.saveOnItsOwn(trace, in: app.store)
                    problem = app.attempt("Saved as its own payment. It's on To do.", closing: false,
                                          undo: { try CaptureService.undoSaveOnItsOwn(id, trace: trace, in: app.store) }) {}
                } catch {
                    problem = StoreError.from(error).errorDescription
                }
            }
        }

        /// The card or account number this automatic entry came from, offered for linking to the account it's on now.
        /// It stays after an edit, so correcting the account once can make it the account for every purchase after.
        @ViewBuilder private func linkOffer(_ record: EntryRecord) -> some View {
            let account = record.lines.compactMap { app.record($0.accountId) }.first { $0.kind.isBalanceSheet && $0.kind != .lent }
            if let hint = record.cardHint, let account, app.store.linkedAccount(forCard: hint) != account.id {
                let card = hint.count == 4 && hint.allSatisfy(\.isNumber) ? "card ••\(hint)"
                    : hint.hasPrefix("account ") ? "account ••\(hint.dropFirst(8))" : hint
                Button {
                    problem = app.attempt("Done. \(card.prefix(1).uppercased() + card.dropFirst()) will go to \(app.accountLabel(account.id)).") {
                        try app.store.linkCard(hint, to: account.id)
                        try app.store.markReviewed(record.id)
                    }
                } label: { Text("Always use \(app.accountLabel(account.id)) for \(card)").multilineTextAlignment(.center) }
                .buttonStyle(QuietButtonStyle())
            }
        }

        /// What else an entry could really have been. Every choice can be undone from the message that follows.
        @ViewBuilder private func more(_ record: EntryRecord) -> some View {
            let s = app.snapshot
            let throughOwn = record.lines.contains { app.record($0.accountId).map { $0.kind.isBalanceSheet && $0.kind != .lent } ?? false }
            let people = s.accounts.filter { $0.kind == .lent && !$0.archived }
            // Money in counts: a bank saying it "received" your loan payment means it left your account
            let couldPayDebt = (record.kind == .expense || record.kind == .income || app.store.isMoveBetweenOwnMoney(record))
                && !s.debts.isEmpty && record.lines.contains { app.record($0.accountId)?.kind.isAsset == true }
            let peopleOwed = app.store.canRecordAsPayBack(record) ? app.lent.filter { $0.youOwe && !$0.archived } : []
            let couldLend = throughOwn && (record.kind == .expense || record.kind == .income)
            let couldSplit = throughOwn && record.kind == .expense
            let couldFlip = app.store.canFlip(record)
            let plain = app.store.plainChoices(record)
            let own = record.lines.first { app.record($0.accountId).map { $0.kind.isBalanceSheet && $0.kind != .lent } ?? false }?.accountId
            // Cards and loans have their own payment choice below, with interest
            let otherAccounts = s.accounts.filter { $0.kind.isAsset && $0.kind != .lent && $0.id != own }
            let twins = app.store.mergeCandidates(for: record)
            if couldPayDebt || couldLend || couldFlip || !plain.isEmpty || !peopleOwed.isEmpty || !twins.isEmpty {
                Menu {
                    if !twins.isEmpty {
                        Section("It's already here, the same as") {
                            ForEach(twins) { other in
                                Button(twinLabel(other, own: own)) { join(record, with: other, own: own) }
                            }
                        }
                    }
                    if couldFlip {
                        Button(record.kind == .income ? "Money went out, not in" : "Money came in, not out") {
                            change(record, to: .flip, own: own)
                        }
                    }
                    if !peopleOwed.isEmpty {
                        Section("I paid back") {
                            ForEach(peopleOwed) { p in
                                Button(app.accountLabel(p.id)) {
                                    change(record, to: .payBack(person: p.id), own: own,
                                           done: "Saved as a payment to \(app.accountLabel(p.id)).")
                                }
                            }
                        }
                    }
                    if couldLend && !otherAccounts.isEmpty {
                        Section(record.kind == .expense ? "I moved it to my account" : "It came from my account") {
                            ForEach(otherAccounts) { a in
                                Button(app.accountLabel(a.id)) { moveBetweenOwn(record, other: a) }
                            }
                        }
                    }
                    if couldSplit {
                        Button("Split it with others") { app.open(.splitEntry(record.id)) }
                    }
                    if couldPayDebt {
                        Button("This was a loan or card payment") { app.open(.entryAsDebtPayment(record.id)) }
                    }
                    if couldLend {
                        Section(record.kind == .expense ? "I lent all of it to" : "It came from a person") {
                            ForEach(people) { p in
                                Button(app.accountLabel(p.id)) {
                                    change(record, to: .lending(person: p.id), own: own,
                                           done: record.kind == .expense ? "Saved as money lent." : "Saved as money from \(app.accountLabel(p.id)).")
                                }
                            }
                            Button("Someone new…") { askingName = true }
                        }
                    }
                    if !plain.isEmpty {
                        Section("It was only") {
                            ForEach(plain, id: \.account) { choice in
                                Button(choice.income ? "Money into \(app.accountLabel(choice.account))" : "Money out of \(app.accountLabel(choice.account))") {
                                    change(record, to: .plain(keeping: choice.account), own: choice.account)
                                }
                            }
                        }
                    }
                } label: {
                    Text("It was something else").frame(maxWidth: .infinity, minHeight: 46)
                        .rdText(.label).foregroundStyle(Theme.primary)
                        .background(Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border.opacity(0.6)))
                }
                .accessibilityIdentifier(couldPayDebt ? "wasDebtPayment" : "wasLending")
                .alert(record.kind == .expense ? "Who did you lend it to?" : "Who was it from?", isPresented: $askingName) {
                    TextField("Name", text: $personName).accessibilityIdentifier("personName")
                    Button("Cancel", role: .cancel) { personName = "" }
                    Button("Save") {
                        let name = personName.trimmingCharacters(in: .whitespaces)
                        personName = ""
                        guard !name.isEmpty else { return }
                        var id: UUID?
                        problem = app.attempt(undo: { [store = app.store] in if let id { try store.undoChange(id) } },
                                              saying: { (record.kind == .expense ? "Saved as money lent to \(name)." : "Saved as money from \(name).") + now(own) }) {
                            let person = try app.store.lentAccount(named: name)
                            id = try app.store.change(record.id, to: .lending(person: person.id))
                        }
                    }
                }
            }
        }

        /// Saves what the entry really was, says how the account stands now, and offers Undo
        private func change(_ record: EntryRecord, to change: LedgerStore.EntryChange, own: UUID?, done: String? = nil,
                            alsoRestore: [UUID] = []) {
            var id: UUID?
            let message: () -> String = {
                guard let id, let fresh = app.store.entryRecord(id) else { return done ?? "Changed." }
                let said = done ?? (fresh.kind == .income ? "Changed to money in." : fresh.kind == .expense ? "Changed to money out." : "Changed.")
                return said + now(own)
            }
            problem = app.attempt(undo: { [store = app.store] in if let id { try store.undoChange(id, alsoRestore: alsoRestore) } },
                                  saying: message) {
                id = try app.store.change(record.id, to: change)
            }
        }

        /// "Salary · 24 Nov", with the account when it's another one
        private func twinLabel(_ other: EntryRecord, own: UUID?) -> String {
            let theirs = other.lines.first { app.record($0.accountId).map { $0.kind.isBalanceSheet && $0.kind != .lent } ?? false }?.accountId
            let day = other.date.formatted(.dateTime.day().month(.abbreviated))
            let place = theirs != nil && theirs != own ? " · \(app.accountLabel(theirs!))" : ""
            return "\(other.memo.isEmpty ? "No name" : other.memo) · \(day)\(place)"
        }

        /// The same payment saved twice: joined into one, counted once, with Undo
        private func join(_ record: EntryRecord, with other: EntryRecord, own: UUID?) {
            var merged: LedgerStore.Merge?
            problem = app.attempt(undo: { [store = app.store] in if let merged { try store.undoMerge(merged) } },
                                  saying: { "Joined. It's counted once." + now(own) }) {
                merged = try app.store.merge(record.id, into: other.id)
            }
        }

        /// " ADCB CURRENT is now AED 6,629.98."
        private func now(_ account: UUID?) -> String {
            guard let account, app.record(account) != nil else { return "" }
            return " \(app.accountLabel(account)) is now \(app.money(app.snapshot.balance(account)))."
        }

        private func moveBetweenOwn(_ record: EntryRecord, other: LedgerAccountRecord) {
            let name = app.accountLabel(other.id)
            let twin = app.store.transferTwin(of: record, in: other.id)
            let lookalike = twin == nil && !app.store.possibleTransferTwins(of: record, in: other.id).isEmpty
            let moved = "Saved as a transfer \(record.kind == .expense ? "to" : "from") \(name)."
            let done = twin != nil
                ? moved + " The matching item in \(name) was the same money, so it was removed."
                : lookalike
                    ? moved + " \(name) has another item of the same amount. If it's the same money, join them."
                    : moved
            change(record, to: .transfer(other: other.id), own: nil, done: done, alsoRestore: twin.map { [$0.id] } ?? [])
        }

        private func history(_ record: EntryRecord) -> some View {
            let ids = Set([record.id] + [record.replacesId].compactMap { $0 })
            let trail = app.store.auditTrail.filter { ids.contains($0.subjectId) }
            return VStack(alignment: .leading, spacing: 8) {
                Text("History").rdText(.detailStrong)
                ForEach(trail, id: \.id) { a in
                    HStack(alignment: .top) {
                        Text(private: app.hidesDetails ? a.action : a.summary).rdText(.caption)
                        Spacer()
                        Text(a.date.formatted(date: .abbreviated, time: .shortened)).rdText(.caption).foregroundStyle(Theme.muted)
                    }
                }
                HStack {
                    Text("Added").rdText(.caption)
                    Spacer()
                    Text(record.createdAt.formatted(date: .abbreviated, time: .shortened)).rdText(.caption).foregroundStyle(Theme.muted)
                }
            }
            .padding(.top, 28)
        }
    }

    /// Automatic entries still to check, from Home's "Needs you"
    struct ReviewList: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            let waiting = app.transactions.filter(\.needsReview)
            Text("Added from Apple Pay, bank messages or Siri. Check that each one looks right.")
                .rdText(.body).foregroundStyle(Theme.muted).padding(.bottom, 16)
            if waiting.isEmpty {
                EmptyNote(text: "All checked. Nothing waiting.")
            } else {
                Divided(items: waiting) { TransactionRow(t: $0) }
                Button("Everything looks right") {
                    app.attempt("All marked as checked.") { try app.store.markAllReviewed() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 20)
            }
        }
    }

    /// Picks the card or loan an expense really paid, then opens the payment form for it
    struct DebtChoice: View {
        let replacing: EntryRecord
        @Environment(AppModel.self) private var app
        @State private var debtId: UUID?

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Text("Choose the card or loan it paid. It's saved again as a payment with the interest split off, and replaces the original, so nothing is counted twice.")
                    .rdText(.body).foregroundStyle(Theme.muted)
                AccountChoice(label: "Paid", selection: $debtId, accounts: app.cards + app.loans)
                if let debtId, let debt = app.record(debtId) {
                    PayDebtForm(debt: debt, replacing: replacing).id(debtId)
                }
            }
            .onAppear { if debtId == nil { debtId = (app.cards + app.loans).first?.id } }
        }
    }
}
