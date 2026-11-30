//
//  RedesignAccounts.swift
//  Nokael Money
//
//  An account's page, in three shapes: money you hold, a card or loan you
//  owe, and a person: money lent to them or borrowed from them. Adding accounts, cards and loans; paying
//  a card or loan with the interest split off; and the account's tools:
//  checking against a statement, changing its type, fixing what it started
//  with, and its settings.
//

import SwiftUI
import NokaelCore

extension Redesign {
    struct AccountPage: View {
        let account: Account
        @Environment(AppModel.self) private var app
        @State private var section = "Transactions"
        @State private var name = ""
        @State private var number = ""
        @FocusState private var numberFocused: Bool
        @State private var confirmArchive = false

        var body: some View {
            let record = app.record(account.id)
            VStack(alignment: .leading, spacing: 0) {
                if account.kind == .creditCard {
                    CreditCardFace(balance: app.amount(account.balance), holder: app.isEnhanced ? "" : app.holder,
                                   number: app.hidesAccountNames || account.number.isEmpty ? nil : account.number)
                        .padding(.bottom, 20)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        IconBox(symbol: Redesign.kindSymbol(account.kind), small: true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(app.accountLabel(account.id)).rdText(.detailStrong)
                            Text(app.reference(of: account) + (account.archived ? " · Closed" : "")).rdText(.caption).tracking(1).foregroundStyle(Theme.muted)
                        }
                    }
                    if app.owedNotSet(account.id) {
                        Button { app.open(.finishLoan(account.id)) } label: {
                            Text("Add what's owed").rdText(.balance).foregroundStyle(Theme.primary)
                        }
                        .buttonStyle(.plain).padding(.top, 24)
                        Text("Amount owed not set yet")
                            .rdText(.caption).foregroundStyle(Theme.muted).padding(.top, 4)
                    } else {
                        app.amount(account.shown).rdText(.balance).padding(.top, 24)
                        Text(account.caption)
                            .rdText(.caption).foregroundStyle(Theme.muted).padding(.top, 4)
                    }
                    if let record { Text(checkedLine(record)).rdText(.caption).foregroundStyle(Theme.muted).padding(.top, 2) }
                    if isNew, !app.owedNotSet(account.id), account.kind != .lent, app.store.openingEntry(for: account.id) != nil {
                        Button(account.isLiability ? "Amount wrong? Fix it" : "Balance wrong? Fix it") {
                            app.open(.startingAmount(account.id))
                        }
                        .rdText(.captionStrong).foregroundStyle(Theme.primary)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("fixBalance")
                    }
                    // The balance is shown once, above. Safe to spend only when it says something different
                    if !account.isLiability && account.kind != .lent && record?.spendable == true && app.safe < account.balance {
                        HStack(alignment: .top) {
                            figure(app.money(max(0, app.safe)), "Safe to spend")
                        }
                        .padding(.top, 24)
                    }
                    Redesign.hairline.padding(.top, 24)
                    HStack {
                        if account.isLiability {
                            action("Payment", "arrow.up.right", id: "payDebt") { app.open(.payDebt(account.id, occurrence: nil)) }
                                .disabled(account.balance <= 0)
                            action("Terms", "percent", id: "editDebt") { app.open(.debtTerms(account.id)) }
                        } else if account.kind == .lent && account.youOwe {
                            action("Pay back", "arrow.up.right", id: "payBack") { app.open(.lend(account.id, .payBack)) }
                            action("Borrow more", "arrow.down.left", id: "borrowMore") { app.open(.lend(account.id, .borrow)) }
                        } else if account.kind == .lent {
                            action(account.balance > 0 ? "Lend more" : "Lend", "arrow.up.right", id: "lendMore") { app.open(.lend(account.id, .lend)) }
                            if account.balance > 0 {
                                action("Paid back", "arrow.down.left", id: "paidBack") { app.open(.lend(account.id, .repaid)) }
                            } else {
                                action("Borrow", "arrow.down.left", id: "borrowMore") { app.open(.lend(account.id, .borrow)) }
                            }
                        } else {
                            action("Transfer", "arrow.up.arrow.down", id: "transfer") { app.open(.entry(.transfer)) }
                            action("Check", "checkmark.seal", id: "reconcile") { app.open(.reconcile(account.id)) }
                        }
                        Menu { moreMenu(record) } label: { actionLabel("More", "ellipsis") }
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("More")
                            .accessibilityIdentifier("accountMore")
                    }
                    .padding(.top, 16)
                }
                .rdPanel(padding: 20)

                if account.isLiability, let record { DebtSection(debt: record) }
                if account.kind == .lent && account.balance > 0, let record {
                    // Asking first, writing it off last
                    OweReminder(person: record).padding(.top, 16)
                    Button("They won't pay it back") { app.open(.lend(account.id, .forgive)) }
                        .buttonStyle(QuietButtonStyle()).padding(.top, 10)
                        .accessibilityIdentifier("forgive")
                }

                HStack(spacing: 0) {
                    ForEach(["Transactions", "Details"], id: \.self) { s in
                        Button { section = s } label: {
                            Text(s).rdText(.captionStrong)
                                .foregroundStyle(section == s ? Theme.primary : Theme.muted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(alignment: .bottom) { Rectangle().fill(section == s ? Theme.primary : .clear).frame(height: 1.5) }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                .padding(.top, 24)
                .padding(.bottom, 8)

                if section == "Transactions" {
                    transactions
                } else if let record {
                    details(record)
                }
            }
            .confirmationDialog("Move \(app.accountLabel(account.id)) to closed accounts?", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("Move to closed accounts", role: .destructive) { setArchived(true) }
                    .accessibilityIdentifier("confirmCloseAccount")
            } message: { Text(archiveWarning) }
        }

        /// Added in the last two weeks, or with little in it: the time a typed balance is most often wrong
        private var isNew: Bool {
            guard let opening = app.store.openingEntry(for: account.id) else { return false }
            let days = app.snapshot.calendar.dateComponents([.day], from: opening.date, to: app.snapshot.today).day ?? 0
            return days < 14 || app.snapshot.entries(touching: account.id).count < 10
        }

        private func checkedLine(_ r: LedgerAccountRecord) -> String {
            if let d = r.lastReconciledAt { return "Checked against a statement \(d.formatted(.relative(presentation: .named)))" }
            if let d = app.snapshot.lastConfirmed[r.id] { return "Last activity \(d.formatted(.relative(presentation: .named)))" }
            return "No activity yet"
        }

        @ViewBuilder private var transactions: some View {
            let running = app.snapshot.ledger.runningBalance(of: account.id).reversed()
            let after = Dictionary(running.map { ($0.entry.id, $0.balance) }, uniquingKeysWith: { a, _ in a })
            let items = app.transactions(touching: account.id)
            if items.isEmpty { EmptyNote(text: "Nothing in this account yet.") }
            VStack(spacing: 0) {
                ForEach(Array(items.prefix(150).enumerated()), id: \.element.id) { i, t in
                    VStack(alignment: .trailing, spacing: 0) {
                        TransactionRow(t: t)
                        if let balance = after[t.id] {
                            Text(private: afterLine(balance))
                                .rdText(.caption).foregroundStyle(Theme.muted).padding(.bottom, 10).padding(.trailing, 4)
                        }
                    }
                    if i < min(items.count, 150) - 1 { Redesign.hairline }
                }
            }
        }

        private func details(_ r: LedgerAccountRecord) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Field(label: "Name") {
                    TextField("Name", text: $name)
                        .submitLabel(.done)
                        .onSubmit(rename)
                        .onAppear { name = r.name }
                }
                if r.kind.isBalanceSheet && r.kind != .lent && !app.hidesAccountNames {
                    AccountNumberField(text: $number, accountId: r.id)
                        .focused($numberFocused)
                        .onAppear { number = r.accountNumber ?? "" }
                        .onChange(of: numberFocused) { _, focused in if !focused { saveNumber() } }
                        .onSubmit(saveNumber)
                        .onDisappear(perform: saveNumber)
                }
                DetailCard {
                    DetailRow(label: "Type", value: Redesign.kindName(r.kind))
                    if app.hidesAccountNames || !(r.kind.isBalanceSheet && r.kind != .lent) {
                        DetailRow(label: "Last digits", value: app.hidesAccountNames ? "Hidden" : account.number.isEmpty ? "Not given" : "••\(account.number)")
                    }
                    if let bank = r.institution, !bank.isEmpty { DetailRow(label: "Bank", value: app.hidesAccountNames ? "Hidden" : bank) }
                    DetailRow(label: "Currency", value: r.currency)
                }
                if r.kind == .lent { PayBackBy(person: r) }
                ToggleRow(title: "Include in total", isOn: setting(r, \.includeInNetWorth))
                if r.kind.isAsset && r.kind != .lent {
                    ToggleRow(title: "Money I can spend", detail: "Counts towards safe to spend.", isOn: setting(r, \.spendable))
                }
                if r.kind != .loan || r.onBudget {
                    ToggleRow(title: "Part of my budget",
                              detail: r.kind == .creditCard ? "Spending on the card counts in your budget." : "You can plan this money in Budget.",
                              isOn: setting(r, \.onBudget))
                }
            }
        }

        private func setting(_ r: LedgerAccountRecord, _ key: ReferenceWritableKeyPath<LedgerAccountRecord, Bool>) -> Binding<Bool> {
            Binding(get: { r[keyPath: key] }, set: { value in
                app.attempt(closing: false) { try app.store.updateAccount(r) { $0[keyPath: key] = value } }
                    .map { app.toast = Toast(message: $0, isError: true) }
            })
        }

        /// Optional: an empty field clears it, too few digits leave it as it was
        private func saveNumber() {
            guard let r = app.record(account.id), !app.hidesAccountNames else { return }
            let typed = number.trimmingCharacters(in: .whitespaces)
            let normal = AccountNumber.normalized(typed)
            guard typed.isEmpty || normal != nil, normal != r.accountNumber else { return }
            app.attempt(normal == nil ? "Last digits removed." : "Last digits saved.", closing: false) {
                try app.store.setAccountNumber(account.id, typed: normal)
            }
            .map { app.toast = Toast(message: $0, isError: true) }
        }

        private func rename() {
            guard let r = app.record(account.id) else { return }
            let new = name.trimmingCharacters(in: .whitespaces)
            guard !new.isEmpty, new != r.name else { return }
            app.attempt("Renamed.", closing: false) { try app.store.updateAccount(r) { $0.name = new } }
                .map { app.toast = Toast(message: $0, isError: true) }
        }

        /// Says what leaves the totals, so money doesn't seem to disappear
        private var archiveWarning: String {
            let left = app.snapshot.balance(account.id)
            let inAppOnly = "This only changes the account in Nokael Money. No money moves and nothing is closed outside the app. You can reopen it later."
            guard !left.isZero else { return "It leaves your lists and totals, and its history stays. " + inAppOnly }
            let amount = app.money(left.magnitude)
            return account.isLiability
                ? "\(amount) is still owed. Moving this account to Closed accounts removes that debt from your total, which can make your finances look better than they are. " + inAppOnly
                : "It still has \(amount) in it. Moving this account to Closed accounts removes that amount from your total and Safe to spend. " + inAppOnly
        }

        /// What's left after each entry, in the words the page's header uses: a person's page says who
        /// owes whom, never a minus sign
        private func afterLine(_ balance: Money) -> String {
            guard account.kind == .lent else {
                return "Balance after \(app.money(account.isLiability ? balance.negated : balance))"
            }
            if balance.isZero { return "Then nothing owed" }
            return balance.isNegative ? "Then you owe \(app.money(balance.magnitude))" : "Then owes you \(app.money(balance))"
        }

        private func setArchived(_ archived: Bool) {
            guard let r = app.record(account.id) else { return }
            app.attempt(archived ? "Moved to closed accounts." : "Account reopened.") { try app.store.updateAccount(r) { $0.archived = archived } }
                .map { app.toast = Toast(message: $0, isError: true) }
        }

        @ViewBuilder private func moreMenu(_ r: LedgerAccountRecord?) -> some View {
            if account.kind.holdsMoney || account.isLiability {
                Button("Check the balance") { app.open(.reconcile(account.id)) }
                Button("Import a statement") { app.open(.importStatement(account.id)) }
                    .accessibilityIdentifier("importStatement")
            }
            Button("Change type") { app.open(.accountType(account.id)) }
            if app.store.openingEntry(for: account.id) != nil {
                Button("Fix opening balance") { app.open(.startingAmount(account.id)) }
            }
            Button("Rename and settings") { section = "Details" }
            if account.archived {
                Button("Reopen account") { setArchived(false) }
                    .accessibilityIdentifier("reopenAccount")
            } else {
                Button("Move to closed accounts", role: .destructive) { confirmArchive = true }
                    .accessibilityIdentifier("closeAccount")
            }
        }

        private func figure(_ value: String, _ label: String) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                Text(private: value).rdText(.stat)
                Text(label).rdText(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func action(_ label: String, _ symbol: String, id: String, _ run: @escaping () -> Void) -> some View {
            Button(action: run) { actionLabel(label, symbol) }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(id)
        }

        private func actionLabel(_ label: String, _ symbol: String) -> some View {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 15))
                    .frame(width: 38, height: 38).foregroundStyle(Theme.primary).background(Theme.secondary, in: Circle())
                Text(label).rdText(.caption).foregroundStyle(Theme.foreground)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// A card's or loan's terms, payoff and what paying extra would save
    struct DebtSection: View {
        let debt: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var extraText = ""

        var body: some View {
            let s = app.snapshot
            let item = s.paymentItem(for: debt.id)
            VStack(alignment: .leading, spacing: 0) {
                SectionHeading(title: debt.kind == .creditCard ? "Card details" : "Loan details", action: debt.debtTerms == nil ? "Add" : "Edit") { app.open(.debtTerms(debt.id)) }
                    .padding(.top, 24)
                if let terms = debt.debtTerms {
                    DetailCard {
                        DetailRow(label: "Interest", value: "\(NSDecimalNumber(decimal: terms.annualRatePercent).stringValue)% a year")
                        DetailRow(label: "Monthly payment", value: app.money(terms.monthlyPayment))
                        DetailRow(label: "Due on", value: terms.dueDay.map { "Day \($0)" } ?? "Not set")
                        DetailRow(label: "Paid from", value: item.map { app.accountLabel($0.accountId) } ?? "Not in your bills")
                        DetailRow(label: "Next payment", value: app.fullDay(s.nextPaymentDate(for: debt)))
                    }
                    if let payoff = s.payoff(for: debt) {
                        SectionHeading(title: "When will it be paid off?").padding(.top, 24)
                        DetailCard { payoffRows(payoff) }
                        planner(terms, payoff: payoff)
                    }
                } else {
                    Button { app.open(.debtTerms(debt.id)) } label: {
                        Redesign.explainer("Add the interest rate and monthly payment to see when it's paid off and have the payment set aside each month.")
                    }
                    .buttonStyle(.plain)
                }
                Redesign.footnote(debt.kind == .creditCard
                    ? "Unused credit isn't money you have, so it isn't in Safe to spend."
                    : "This is money you owe. Payments due are already in your bills.")
                    .padding(.top, 16).padding(.horizontal, 4)
            }
        }

        @ViewBuilder private func payoffRows(_ payoff: Payoff) -> some View {
            switch payoff {
            case .alreadyPaidOff: DetailRow(label: "Status", value: "Paid off")
            case .paidOff(let months, let last, let interest, let final):
                DetailRow(label: "Paid off in", value: last.formatted(.dateTime.month(.wide).year()))
                DetailRow(label: "Payments left", value: "\(months)")
                DetailRow(label: "Interest you will still pay", value: app.money(interest))
                DetailRow(label: "Last payment", value: app.money(final))
            case .never(let interest):
                Redesign.footnote("Your payment is smaller than the interest (\(app.money(interest)) a month). The loan never gets smaller. Pay more each month.")
                    .padding(.vertical, 14)
            case .beyondHorizon:
                Redesign.footnote("At this payment it takes more than 50 years to pay off. Pay more each month.").padding(.vertical, 14)
            }
        }

        /// Paying more each month: ready amounts to tap, and the loan now against the loan with more
        @ViewBuilder private func planner(_ terms: DebtTerms, payoff: Payoff) -> some View {
            if app.isPlus {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pay a little more each month").rdText(.section)
                        Text("You finish sooner, and you pay less interest.")
                            .rdText(.body).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        ForEach(Self.extraChoices(for: terms.monthlyPayment), id: \.self) { amount in
                            let chosen = app.parse(extraText) == amount
                            Button { extraText = MoneyFormat.editable(amount) } label: {
                                Text(private: "+ \(app.money(amount))")
                                    .rdText(.captionStrong).lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(chosen ? Theme.background : Theme.primary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(chosen ? Theme.primary : Theme.primary.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("extraChoice")
                        }
                    }
                    Field(label: "Or type how much more, in \(app.currency)") {
                        TextField("0", text: $extraText).keyboardType(.decimalPad).accessibilityIdentifier("extraPayment")
                    }
                    if let extra = app.parse(extraText), extra.isPositive {
                        compare(now: payoff, more: app.snapshot.payoff(for: debt, extra: extra), extra: extra, terms: terms)
                    }
                }
                .padding(16)
                .background(Theme.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 16)
            } else {
                Button { app.open(.paywall(.payoffPlanner)) } label: {
                    HStack { Text("See how to finish sooner"); PlusTag(); Spacer(); Image(systemName: "chevron.right") }
                        .rdText(.detail).foregroundStyle(Theme.primary).frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }

        /// Two short columns, then the difference in one sentence, then how to start
        @ViewBuilder private func compare(now: Payoff, more: Payoff?, extra: Money, terms: DebtTerms) -> some View {
            if case .paidOff(let m0, let d0, let i0, _) = now, case .paidOff(let m1, let d1, let i1, _)? = more {
                HStack(alignment: .top, spacing: 10) {
                    column("Now", "\(app.money(terms.monthlyPayment)) a month", d0, i0, strong: false)
                    column("With \(app.money(extra)) more", "\(app.money(terms.monthlyPayment + extra)) a month", d1, i1, strong: true)
                }
                let months = m0 - m1
                if months > 0 || i0 > i1 {
                    Text(private: "You finish \(months) month\(months == 1 ? "" : "s") sooner and save \(app.money(i0 - i1)).")
                        .rdText(.detailStrong).foregroundStyle(Theme.primary).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("extraResult")
                }
                Button("Change my monthly payment") { app.open(.debtTerms(debt.id)) }
                    .buttonStyle(QuietButtonStyle())
                Text("This only shows what would happen. Nothing changes until you change your payment, or pay more.")
                    .rdText(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else if case .paidOff(_, let d1, _, _)? = more {
                Text(private: "With \(app.money(extra)) more each month, it is paid off in \(d1.formatted(.dateTime.month(.wide).year())).")
                    .rdText(.detailStrong).foregroundStyle(Theme.primary).fixedSize(horizontal: false, vertical: true)
            }
        }

        private func column(_ title: String, _ payment: String, _ date: Date, _ interest: Money, strong: Bool) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).rdText(.captionStrong).foregroundStyle(strong ? Theme.primary : Theme.muted)
                Text(private: payment).rdText(.caption).foregroundStyle(Theme.muted)
                Text(date.formatted(.dateTime.month(.abbreviated).year())).rdText(.stat)
                Text(private: "Interest \(app.money(interest))").rdText(.caption).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(strong ? Theme.primary : Theme.border))
        }

        /// About a tenth, a quarter and a half of the payment, as round amounts: 1, 2 or 5 times a power of ten
        static func extraChoices(for payment: Money) -> [Money] {
            let p = NSDecimalNumber(decimal: payment.decimal).doubleValue
            guard p > 0 else { return [] }
            var seen: [Double] = []
            for share in [0.1, 0.25, 0.5] {
                let x = p * share
                let power = pow(10, floor(log10(x)))
                let step = [1.0, 2.0, 5.0, 10.0].min { abs($0 * power - x) < abs($1 * power - x) }! * power
                if step >= 1, !seen.contains(step) { seen.append(step) }
            }
            return seen.map { Money(Decimal($0), currency: payment.currency) }
        }
    }
}

// MARK: - Adding accounts, cards and loans

extension Redesign {
    /// Adds an account, or, when `startsWithLoan`, something they owe: first "Who do you owe?" (a person,
    /// a loan or a card), then only that one's fields
    struct AddAccountForm: View {
        let startsWithLoan: Bool
        var startKind: AccountKind?
        /// Digits from a bank message, when adding the account it named
        var startNumber: String? = nil
        @Environment(AppModel.self) private var app
        @State private var kind: AccountKind = .bank
        @State private var name = ""
        @State private var balance = ""
        @State private var institution = ""
        @State private var number = ""
        @State private var payment = ""
        @State private var rate = ""
        @State private var dueDay: Int?
        @State private var fundingId: UUID?
        @State private var categoryId: UUID?
        @State private var iOwe = false
        @State private var problem: String?

        private let kinds: [AccountKind] = [.bank, .cash, .savings, .creditCard, .loan, .investment, .lent, .otherAsset]
        /// Who they owe, in the order people think of it
        static let owedTo: [(kind: AccountKind, name: String)] = [(.lent, "A person"), (.loan, "A loan"), (.creditCard, "A credit card")]

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                if startsWithLoan {
                    Field(label: "Who do you owe?") {
                        Pills(options: Self.owedTo.map(\.name),
                              selection: Binding(get: { Self.owedTo.first { $0.kind == kind }?.name ?? "A loan" },
                                                 set: { name in kind = Self.owedTo.first { $0.name == name }?.kind ?? .loan }))
                    }
                    .accessibilityIdentifier("owedTo")
                } else {
                    Field(label: "Type") {
                        Choice(value: $kind, options: kinds) { Redesign.kindName($0) }
                    }
                }
                if kind == .lent && !startsWithLoan {
                    Pills(options: ["They owe me", "I owe them"], selection: Binding(get: { iOwe ? "I owe them" : "They owe me" },
                                                                                   set: { iOwe = $0 == "I owe them" }))
                }
                Field(label: kind == .lent ? "Their name" : "Name") {
                    TextField(kind == .loan ? "e.g. Car loan" : kind == .creditCard ? "e.g. Cashback card" : kind == .cash ? "e.g. Wallet"
                              : kind == .lent ? "e.g. Sam" : "e.g. Everyday account", text: $name)
                        .accessibilityIdentifier(kind.isLiability || startsWithLoan ? "loanName" : "accountName")
                }
                AmountBox(label: kind.isLiability ? "Owed today in \(app.currency)" : kind == .lent ? (iOwe ? "You owe them, in \(app.currency)" : "They owe you, in \(app.currency)")
                          : "Current balance in \(app.currency)", text: $balance, identifier: kind.isLiability || startsWithLoan ? "loanOwed" : "openingBalance")
                if kind != .cash && kind != .lent {
                    Field(label: kind.isLiability ? "Bank or lender (optional)" : "Bank (optional)") {
                        TextField("e.g. City Bank", text: $institution)
                    }
                    AccountNumberField(text: $number, accountId: nil)
                }
                if kind.isLiability {
                    Field(label: kind == .creditCard ? "You pay each month (optional)" : "Monthly instalment (optional)") {
                        TextField("0", text: $payment).keyboardType(.decimalPad).accessibilityIdentifier("loanPayment")
                    }
                    Field(label: "Paid on") {
                        Choice(value: $dueDay, options: [nil] + (1...31).map { Optional($0) }) { $0.map { "Day \($0) of the month" } ?? "Not sure" }
                    }
                    if dueDay != nil {
                        AccountChoice(label: "Paid from", selection: $fundingId, accounts: app.moneyAccounts)
                    }
                    Field(label: "Interest rate, % a year (optional)") {
                        TextField("e.g. 4.5", text: $rate).keyboardType(.decimalPad)
                    }
                    if kind == .loan {
                        LoanCategoryChoice(selection: $categoryId)
                    }
                }
                Text(explanation).rdText(.caption).foregroundStyle(Theme.muted).lineSpacing(3)
                Problem(text: problem)
                Button(kind.isLiability ? "Add \(kind == .loan ? "loan" : "card")" : startsWithLoan ? "Add what you owe" : "Add account", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier(kind.isLiability || startsWithLoan ? "saveLoan" : "addAccount")
            }
            .onAppear {
                if startsWithLoan { kind = startKind ?? .loan; iOwe = true } else if let startKind { kind = startKind }
                if let startNumber, number.isEmpty { number = startNumber }
                fundingId = app.moneyAccounts.first { $0.id == app.store.settings.lastUsedAccountId }?.id ?? app.moneyAccounts.first?.id
            }
        }

        private var explanation: String {
            let base = baseExplanation
            // A debt remembered late: the money may be long spent, so nothing in the accounts moves
            return kind.isLiability || kind == .lent
                ? base + " Your accounts don't change, so you can add it even if the money is already spent."
                : base
        }

        private var baseExplanation: String {
            switch kind {
            case .loan: "Not the original loan: what's left to pay. A loan is money you owe, never counted as cash. With a payment day, the payment joins your bills and is kept aside in safe to spend."
            case .creditCard: "The balance from your banking app or statement. Card spending counts as spending; paying the card is a transfer, not new spending."
            case .lent where startsWithLoan: "What you owe a friend or family member. It counts in your total after debts, not in Safe to spend."
            case .lent: "A friend or family member: what they owe you, or what you owe them. It counts in your total after debts, not in Safe to spend."
            case .savings, .investment, .otherAsset: "Counts in your total after debts. Savings aren't in Safe to spend unless you choose that on the account."
            default: "This balance is added to your total cash and safe to spend."
            }
        }

        private func save() {
            problem = nil
            let title = name.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { problem = kind == .lent ? "Add their name." : "Give the account a name."; return }
            guard let owed = balance.isEmpty ? Money.zero(app.currency) : app.parse(balance), !owed.isNegative else {
                problem = kind.isLiability || startsWithLoan ? "Enter what you owe, or 0." : "Enter the current balance, or 0."; return
            }
            let typedNumber = number.trimmingCharacters(in: .whitespaces)
            if !typedNumber.isEmpty && AccountNumber.normalized(typedNumber) == nil {
                problem = "Enter at least the last \(AccountNumber.minimumDigits) digits of the number, or leave it empty."; return
            }
            let monthly = payment.isEmpty ? nil : app.parse(payment)
            if !payment.isEmpty && monthly?.isPositive != true { problem = "Enter the monthly payment as a number."; return }
            guard let bps = DebtTerms.rateBps(from: rate.isEmpty ? "0" : rate) else {
                problem = "Enter the yearly rate as a percentage, e.g. 4.5, or leave it empty."; return
            }
            let kind = kind
            problem = app.attempt(kind.isLiability ? "\(kind == .loan ? "Loan" : "Card") added. It isn't counted as cash."
                                  : kind == .lent ? "Added to People." : "Account added.") {
                let r = try app.store.addAccount(name: title, kind: kind, balance: kind == .lent && iOwe ? owed.negated : owed, openingDate: Date(),
                                                 institution: institution.isEmpty ? nil : institution)
                if let digits = AccountNumber.normalized(typedNumber), kind != .cash, kind != .lent {
                    try app.store.setAccountNumber(r.id, typed: digits)
                }
                if kind == .loan, categoryId != nil { try app.store.setLoanCategory(categoryId, for: r.id) }
                if kind.isLiability, let monthly {
                    try app.store.saveDebtTerms(DebtTerms(annualRateBps: bps, monthlyPayment: monthly, dueDay: dueDay),
                                                for: r.id, paidFrom: dueDay == nil ? nil : fundingId)
                }
            }
        }
    }

    /// The account's own number, always optional. Banks' messages show a few of its digits, so the
    /// app can tell which account they're about. Warns when it can't be told from another account's.
    struct AccountNumberField: View {
        @Binding var text: String
        let accountId: UUID?
        @Environment(AppModel.self) private var app

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Field(label: "Last digits (optional)") {
                    TextField("e.g. 4521", text: $text)
                        .keyboardType(.numbersAndPunctuation)
                        .textContentType(.none)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .accessibilityIdentifier("accountNumber")
                }
                Redesign.footnote(note)
            }
        }

        private var note: String {
            let typed = text.trimmingCharacters(in: .whitespaces)
            if !typed.isEmpty, AccountNumber.normalized(typed) == nil {
                return "Enter at least the last \(AccountNumber.minimumDigits) digits."
            }
            if !typed.isEmpty, let other = app.store.accountNumberClashes(typed, for: accountId).first {
                let ending = String((AccountNumber.normalized(typed) ?? typed).suffix(AccountNumber.minimumDigits))
                return "\(app.accountLabel(other.id)) also ends in \(ending). Add more digits so the app can tell them apart."
            }
            return "Enter the last digits shown in your bank messages. They stay on this phone."
        }
    }

    /// Where a loan's payments count in Budget and Reports
    struct LoanCategoryChoice: View {
        @Binding var selection: UUID?
        @Environment(AppModel.self) private var app

        var body: some View {
            let s = app.snapshot
            let system = Set([FinanceSnapshot.systemCategory("loanPayments", name: "", in: s.accountRecords)?.id,
                              FinanceSnapshot.systemCategory("interest", name: "", in: s.accountRecords)?.id].compactMap { $0 })
            let choices = s.expenseCategories.filter { !system.contains($0.id) && !$0.archived }
            Field(label: "Counts in budget as") {
                Choice(value: $selection, options: [nil] + choices.map { Optional($0.id) }) { id in
                    id.flatMap { id in choices.first { $0.id == id }?.name } ?? "Loan payments"
                }
            }
            .accessibilityIdentifier("loanCategory")
        }
    }
}

// MARK: - Paying a card or loan

extension Redesign {
    /// A payment to a card or loan, split into what comes off the balance, interest and fees.
    /// Also edits a recorded payment, and records an expense again as one.
    struct PayDebtForm: View {
        let debt: LedgerAccountRecord
        var occurrenceId: UUID?
        var editing: EntryRecord?
        var replacing: EntryRecord?
        @Environment(AppModel.self) private var app

        @State private var key = UUID()
        @State private var amount = ""
        @State private var fundingId: UUID?
        @State private var date = Date()
        @State private var fromStatement = false
        @State private var interestText = ""
        @State private var feesText = ""
        @State private var countsAsBill = false
        @State private var problem: String?
        @State private var loaded = false

        private var s: FinanceSnapshot { app.snapshot }
        private var occurrence: Occurrence? { s.occurrences.first { $0.id == occurrenceId } }
        private var editedParts: LedgerStore.DebtPaymentParts? { editing.flatMap { app.store.debtPaymentParts($0) } }
        /// What was owed before this payment: today's amount, plus what the payment being edited took off
        private var owed: Money { s.owed(debt.id) + (editedParts?.principal ?? .zero(app.currency)) }
        private var money: Money? { app.parse(amount) }

        /// This card's or loan's unpaid monthly bill closest to today, when the form wasn't opened from one
        private var suggestedBill: Occurrence? {
            guard occurrence == nil, editing == nil, replacing == nil, let item = s.paymentItem(for: debt.id) else { return nil }
            return s.occurrences
                .filter { $0.itemId == item.id && !$0.skipped && $0.remaining.isPositive }
                .filter { abs(s.calendar.dateComponents([.day], from: $0.dueDate, to: s.today).day ?? 999) <= 25 }
                .min { abs($0.dueDate.timeIntervalSince(s.today)) < abs($1.dueDate.timeIntervalSince(s.today)) }
        }

        private var split: PaymentSplit? {
            guard let money, money.isPositive else { return nil }
            let zero = Money.zero(app.currency)
            if fromStatement || editing != nil {
                guard let interest = interestText.isEmpty ? zero : app.parse(interestText),
                      let fees = feesText.isEmpty ? zero : app.parse(feesText) else { return nil }
                return DebtCalculator.split(payment: money, owed: owed, annualRateBps: 0, interest: interest, fees: fees)
            }
            return DebtCalculator.split(payment: money, owed: owed, annualRateBps: debt.debtRateBps ?? 0)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                AmountBox(label: "Payment in \(app.currency)", text: $amount, owed: editing == nil ? owed.decimal : nil,
                          autofocus: replacing == nil, identifier: "debtPaymentAmount")
                if let occurrence {
                    Text("Due \(app.fullDay(occurrence.dueDate))").rdText(.caption).foregroundStyle(Theme.muted)
                }
                AccountChoice(label: "Paid from", selection: $fundingId, accounts: app.moneyAccounts)
                Field(label: "Payment date") { DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden() }

                if editing == nil {
                    ToggleRow(title: "Use the amounts on my statement", isOn: $fromStatement)
                }
                if fromStatement || editing != nil {
                    Field(label: "Interest charged") { TextField("0", text: $interestText).keyboardType(.decimalPad) }
                    Field(label: "Fees charged") { TextField("0", text: $feesText).keyboardType(.decimalPad) }
                }
                if let split {
                    DetailCard {
                        DetailRow(label: fromStatement || editing != nil || debt.debtRateBps == nil ? "Interest" : "Interest (estimated)", value: app.money(split.interest))
                        if split.fees.isPositive { DetailRow(label: "Fees", value: app.money(split.fees)) }
                        DetailRow(label: "Lowers what you owe by", value: app.money(split.principal))
                        if editing == nil { DetailRow(label: "You'll owe after", value: app.money(owed - split.principal)) }
                    }
                    if split.overpaid.isPositive {
                        Problem(text: "That's \(app.money(split.overpaid)) more than you owe. Lower the payment.")
                    }
                }
                Redesign.footnote(debt.debtRateBps == nil && !fromStatement
                    ? "Without an interest rate, the app counts the full payment against what you owe. Add the rate under Terms, or use your statement's amounts."
                    : "This is about one month of interest at the rate you gave. Your lender's figure may differ a little. Use your statement's amounts to match it exactly.")
                if let bill = suggestedBill {
                    ToggleRow(title: "Counts as the \(bill.dueDate.formatted(.dateTime.month(.wide))) payment",
                              detail: "\(app.money(bill.remaining)) was due \(app.day(bill.dueDate)). Turn on if this payment is it, so it isn't held back again.",
                              isOn: $countsAsBill)
                }
                Redesign.footnote("This lowers your balance in the app and what you owe. Only interest and fees count as new spending. No bank payment is sent.")
                Problem(text: problem)
                Button(editing == nil && replacing == nil ? "Add payment" : "Save", action: record)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("recordDebtPayment")
                if let occurrence {
                    Button("Skip this one") {
                        problem = app.attempt("Skipped. It's no longer held back.") { try app.store.skip(occurrenceId: occurrence.id) }
                    }
                    .buttonStyle(QuietButtonStyle())
                }
            }
            .onAppear(perform: load)
        }

        private func load() {
            guard !loaded else { return }
            loaded = true
            if let editing, let parts = editedParts {
                amount = MoneyFormat.editable(parts.total)
                fundingId = parts.funding.id
                date = editing.date
                interestText = MoneyFormat.editable(parts.interest, emptyWhenZero: true)
                feesText = MoneyFormat.editable(parts.fees, emptyWhenZero: true)
                return
            }
            // The account it left; money in saved by mistake (a bank saying it "received" the payment) left it too
            if let replacing, let paid = replacing.entry.lines.first(where: { $0.amount.isNegative && app.record($0.accountId)?.kind.isAsset == true })
                ?? replacing.entry.lines.first(where: { app.record($0.accountId).map { $0.kind.isAsset && $0.kind != .lent } ?? false }) {
                amount = MoneyFormat.editable(paid.amount.magnitude)
                fundingId = paid.accountId
                date = replacing.date
                return
            }
            let item = s.paymentItem(for: debt.id)
            if let suggested = occurrence?.remaining ?? debt.debtTerms?.monthlyPayment {
                // Never suggest more than clears the debt with this month's interest
                let clears = owed + DebtCalculator.monthlyInterest(owed: owed, annualRateBps: debt.debtRateBps ?? 0)
                amount = MoneyFormat.editable(Money.min(suggested, clears), emptyWhenZero: true)
            }
            fundingId = item?.accountId ?? app.store.settings.lastUsedAccountId ?? app.moneyAccounts.first?.id
            if let occurrence { date = min(Date(), max(occurrence.dueDate, s.today)) }
        }

        private func record() {
            problem = nil
            guard let money, money.isPositive else { problem = "Enter the payment."; return }
            guard let fundingId else { problem = "Choose the account you paid from."; return }
            guard let split else { problem = "Enter interest and fees as numbers."; return }
            guard split.overpaid.isZero else { problem = "That's more than you owe. Lower the payment."; return }
            var id: UUID?
            if let editing {
                problem = app.attempt("Payment updated.") {
                    try app.store.editDebtPayment(editing.id, from: fundingId, amount: money, interest: split.interest, fees: split.fees, date: date)
                }
            } else if let replacing {
                problem = app.attempt(undo: { [store = app.store] in if let id { try store.undoChange(id) } },
                                      saying: { "Saved as a payment to \(app.accountLabel(debt.id)). \(app.accountLabel(fundingId)) is now \(app.money(app.snapshot.balance(fundingId)))." }) {
                    id = try app.store.change(replacing.id, to: .debtPayment(debt: debt.id, from: fundingId, amount: money,
                                                                             interest: split.interest, fees: split.fees, date: date))
                }
            } else {
                problem = app.attempt("Payment saved. Your cash and what you owe are updated.",
                                      undo: { [store = app.store] in if let id { try store.void(id) } }) {
                    id = try app.store.payDebt(debt.id, from: fundingId, amount: money, interest: split.interest, fees: split.fees,
                                               date: date, key: key, occurrenceId: occurrenceId ?? (countsAsBill ? suggestedBill?.id : nil))
                }
            }
        }
    }

    struct DebtTermsForm: View {
        let debt: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var owedText = ""
        @State private var rate = ""
        @State private var payment = ""
        @State private var dueDay: Int?
        @State private var addBill = true
        @State private var fundingId: UUID?
        @State private var categoryId: UUID?
        @State private var problem: String?

        private var opening: EntryRecord? { app.store.openingEntry(for: debt.id) }
        private var recordedOwed: Money { (opening?.entry.amount(on: debt.id) ?? .zero(app.currency)).magnitude }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Field(label: "Owed when added") {
                    TextField("0", text: $owedText).keyboardType(.decimalPad).accessibilityIdentifier("owedWhenAdded")
                }
                Redesign.footnote("If this was typed wrong, fix it here. Payments since \(opening.map { app.day($0.date) } ?? "then") stay as they are.")
                Field(label: "Interest rate, % a year") { TextField("e.g. 4.5", text: $rate).keyboardType(.decimalPad).accessibilityIdentifier("debtRate") }
                Field(label: "Monthly payment") { TextField("0", text: $payment).keyboardType(.decimalPad).accessibilityIdentifier("debtPayment") }
                Field(label: "Due on") {
                    Choice(value: $dueDay, options: [nil] + (1...31).map { Optional($0) }) { $0.map { "Day \($0)" } ?? "Not set" }
                }
                ToggleRow(title: "Add to my bills",
                          detail: addBill ? "The payment shows in Bills each month and is kept aside in safe to spend until paid." : "The payment won't be kept aside.",
                          isOn: $addBill)
                if addBill { AccountChoice(label: "Paid from", selection: $fundingId, accounts: app.moneyAccounts) }
                if debt.kind == .loan { LoanCategoryChoice(selection: $categoryId) }
                Problem(text: problem)
                Button("Save", action: { save() }).buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("saveTerms")
                if debt.debtTerms != nil {
                    Button("Remove rate and payment") { save(clearing: true) }.buttonStyle(QuietButtonStyle())
                }
            }
            .onAppear {
                let item = app.snapshot.paymentItem(for: debt.id)
                if let terms = debt.debtTerms {
                    rate = NSDecimalNumber(decimal: terms.annualRatePercent).stringValue
                    payment = MoneyFormat.editable(terms.monthlyPayment)
                    dueDay = terms.dueDay
                    addBill = item != nil
                }
                fundingId = item?.accountId ?? app.store.settings.lastUsedAccountId ?? app.moneyAccounts.first?.id
                categoryId = debt.debtCategoryId
                owedText = MoneyFormat.editable(recordedOwed, emptyWhenZero: true)
            }
        }

        private func save(clearing: Bool = false) {
            problem = nil
            guard let owed = app.parse(owedText.isEmpty ? "0" : owedText) else { problem = "Enter what was owed as a number."; return }
            let untouched = debt.debtTerms == nil && rate.isEmpty && payment.isEmpty && !clearing
            var terms: DebtTerms?
            if !clearing && !untouched {
                guard let bps = DebtTerms.rateBps(from: rate.isEmpty ? "0" : rate) else { problem = "Enter the yearly rate as a percentage, e.g. 4.5."; return }
                guard let monthly = app.parse(payment), monthly.isPositive else { problem = "Enter the monthly payment."; return }
                if addBill && dueDay == nil { problem = "Choose the due day so the payment can be added to your bills."; return }
                if addBill && fundingId == nil { problem = "Choose the account you pay from."; return }
                terms = DebtTerms(annualRateBps: bps, monthlyPayment: monthly, dueDay: dueDay)
            }
            problem = app.attempt("Saved.") {
                if owed.magnitude != recordedOwed { try app.store.correctOpeningBalance(debt.id, to: owed.magnitude.negated) }
                if !untouched { try app.store.saveDebtTerms(terms, for: debt.id, paidFrom: addBill ? fundingId : nil) }
                if debt.kind == .loan, categoryId != debt.debtCategoryId { try app.store.setLoanCategory(categoryId, for: debt.id) }
            }
        }
    }
}

// MARK: - Account tools

extension Redesign {
    struct ReconcileForm: View {
        let account: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var date = Date()
        @State private var balance = ""
        @State private var reason = ""
        @State private var problem: String?

        var body: some View {
            let liability = account.kind.isLiability
            let entered = app.parse(balance).map { liability ? $0.negated : $0 }
            let check = entered.map { Reconciler.check(ledger: app.snapshot.ledger, accountId: account.id, statementDate: date, statementBalance: $0) }
            VStack(alignment: .leading, spacing: 16) {
                Text("Type the closing balance from your statement or banking app. If it differs, we'll correct the difference.")
                    .rdText(.body).foregroundStyle(Theme.muted)
                AmountBox(label: liability ? "Owed on the statement, in \(app.currency)" : "Statement balance in \(app.currency)", text: $balance)
                Field(label: "Statement date") { DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden() }
                if let check {
                    DetailCard {
                        DetailRow(label: "Saved here", value: app.money(liability ? check.calculated.negated : check.calculated))
                        DetailRow(label: "On the statement", value: app.money(liability ? check.statement.negated : check.statement))
                        DetailRow(label: "Difference", value: app.money(check.difference.magnitude))
                    }
                    if check.matches {
                        Label("They match.", systemImage: "checkmark.seal").rdText(.detail).foregroundStyle(Theme.primary)
                    } else {
                        Field(label: "Why is it different? (needed to correct it)") { TextField("e.g. Bank fee I missed", text: $reason) }
                    }
                }
                Problem(text: problem)
                Button(check?.matches == false ? "Save balance" : "Confirm", action: confirm)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(check == nil)
            }
        }

        private func confirm() {
            guard let value = app.parse(balance) else { problem = "Enter the statement balance."; return }
            let statement = account.kind.isLiability ? value.negated : value
            problem = app.attempt("Checked against your statement.") {
                try app.store.reconcile(accountId: account.id, statementDate: date, statementBalance: statement,
                                        reason: reason.trimmingCharacters(in: .whitespaces).isEmpty ? nil : reason)
            }
        }
    }

    struct AccountTypeForm: View {
        let account: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var kind: AccountKind = .bank
        @State private var moveTo: UUID?
        @State private var problem: String?

        private let kinds: [AccountKind] = [.bank, .cash, .savings, .creditCard, .loan, .investment, .lent, .otherAsset]

        var body: some View {
            let count = app.store.movableEntries(of: account.id, to: nil).count
            let others = app.accounts.filter { $0.id != account.id && $0.kind.isAsset && $0.kind != .lent }
            VStack(alignment: .leading, spacing: 16) {
                Field(label: "This is a") { Choice(value: $kind, options: kinds) { Redesign.kindName($0) } }
                    .accessibilityIdentifier("accountTypePicker")
                Redesign.footnote(footer)
                if count > 0 {
                    Field(label: String(localized: "\(count) items are saved here. Move them to")) {
                        Choice(value: $moveTo, options: [nil] + others.map { Optional($0.id) }) { $0 == nil ? "Keep them here" : app.accountLabel($0) }
                    }
                    .accessibilityIdentifier("moveEntriesTo")
                    Redesign.footnote("Spending that came from another account? Move it there. Transfers between the two accounts stay where they are.")
                }
                Problem(text: problem)
                Button("Save") {
                    problem = app.attempt("Account type changed.") {
                        try app.store.changeAccountType(account.id, to: kind, movingEntriesTo: moveTo)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(kind == account.kind && moveTo == nil)
                .accessibilityIdentifier("saveAccountType")
            }
            .onAppear { kind = account.kind }
        }

        private var footer: String {
            guard kind != account.kind else { return "Choose what this account really is." }
            if kind.isLiability && !account.kind.isLiability {
                return "This becomes what you owe, and stops counting as money to spend. Add the monthly payment on its page afterwards."
            }
            if account.kind.isLiability && !kind.isLiability { return "What you owed becomes money you have. Its monthly payment is removed from your bills." }
            if kind == .lent { return "This becomes what they owe you. It stays in your total after debts, but no longer counts as money you can spend." }
            return "Balances stay as they are."
        }
    }

    struct StartingAmountForm: View {
        let account: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var amount = ""
        @State private var problem: String?
        @State private var askBelowZero = false
        /// A person's account can start either way round: what they owe you, or what you owe them
        @State private var iOwe = false

        var body: some View {
            let liability = account.kind.isLiability
            let person = account.kind == .lent
            let opening = app.store.openingEntry(for: account.id)?.entry.amount(on: account.id) ?? .zero(app.currency)
            let entered = app.parse(amount).map { liability || (person && iOwe) ? $0.negated : $0 }
            VStack(alignment: .leading, spacing: 16) {
                Text(person ? "What you and \(app.accountLabel(account.id)) owed each other when you added them. Fix it if it's wrong."
                     : "How much \(app.accountLabel(account.id)) \(liability ? "owed" : "had") when you added it. Change it if it was typed wrong. Everything after stays the same.")
                    .rdText(.body).foregroundStyle(Theme.muted)
                if person {
                    Pills(options: ["They owe me", "I owe them"], selection: Binding(get: { iOwe ? "I owe them" : "They owe me" },
                                                                                   set: { iOwe = $0 == "I owe them" }))
                }
                AmountBox(label: person ? (iOwe ? "You owe them, in \(app.currency)" : "They owe you, in \(app.currency)")
                          : "Opening balance in \(app.currency)", text: $amount, identifier: "startingAmount")
                if let entered {
                    let now = app.snapshot.balance(account.id) - opening + entered
                    if person {
                        DetailCard { DetailRow(label: now.isNegative ? "You'll owe them now" : "They'll owe you now", value: app.money(now.magnitude)) }
                    } else {
                        DetailCard { DetailRow(label: liability ? "You'll owe now" : "Balance now", value: app.money(liability ? now.negated : now)) }
                    }
                }
                Problem(text: problem)
                Button("Save") {
                    guard let entered else { problem = "Enter the amount."; return }
                    let now = app.snapshot.balance(account.id) - opening + entered
                    // Owing a person is a normal state, not a balance below zero
                    if !liability && !person && now.isNegative { askBelowZero = true; return }
                    save(entered)
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("saveStartingAmount")
            }
            .confirmationDialog("Is that right?", isPresented: $askBelowZero, titleVisibility: .visible) {
                Button("Yes") { if let entered { save(entered) } }
                Button("Change it", role: .cancel) {}
            } message: {
                if let entered {
                    Text("This means \(app.accountLabel(account.id)) is \(app.money((app.snapshot.balance(account.id) - opening + entered).magnitude)) below zero.")
                }
            }
            .onAppear {
                let opening = app.store.openingEntry(for: account.id)?.entry.amount(on: account.id) ?? .zero(app.currency)
                amount = MoneyFormat.editable(opening.magnitude, emptyWhenZero: true)
                iOwe = account.kind == .lent && opening.isNegative
            }
        }

        private func save(_ entered: Money) {
            problem = app.attempt("Opening balance fixed.") { try app.store.correctOpeningBalance(account.id, to: entered) }
        }
    }

    /// A loan started from a statement: its payment and day are known, what's left isn't yet
    struct FinishLoanForm: View {
        let loan: LedgerAccountRecord
        @Environment(AppModel.self) private var app
        @State private var name = ""
        @State private var owed = ""
        @State private var rate = ""
        @State private var problem: String?

        var body: some View {
            let item = app.snapshot.paymentItem(for: loan.id)
            VStack(alignment: .leading, spacing: 16) {
                Field(label: "Name") {
                    TextField(loan.name, text: $name).accessibilityIdentifier("loanName")
                }
                Text("How much do you still have to pay back?").rdText(.section)
                    .fixedSize(horizontal: false, vertical: true)
                AmountBox(label: "Still to pay back, in \(app.currency)", text: $owed, identifier: "loanOwed")
                Text("Not your bank balance. Look for \u{201C}left to pay\u{201D} on your loan statement or bank app.")
                    .rdText(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Field(label: "Interest rate, % a year (optional)") {
                    TextField("e.g. 4.5", text: $rate).keyboardType(.decimalPad)
                }
                if let terms = loan.debtTerms {
                    DetailCard {
                        DetailRow(label: "Monthly payment", value: app.money(terms.monthlyPayment))
                        DetailRow(label: "Due on", value: terms.dueDay.map { "Day \($0)" } ?? "Not set")
                        if let item { DetailRow(label: "Paid from", value: app.accountLabel(item.accountId)) }
                    }
                }
                Text("Payments already saved stay as they are.")
                    .rdText(.caption).foregroundStyle(Theme.muted).lineSpacing(3)
                Problem(text: problem)
                Button("Save", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("finishLoan")
                if app.store.canDropUnfinishedLoan(loan.id) {
                    Button("This is not a loan") {
                        problem = app.attempt("Loan removed.") {
                            try app.store.dropUnfinishedLoan(loan.id)
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityIdentifier("notALoan")
                } else {
                    Text("Not a loan? Open it from Accounts, tap More, then Change type.")
                        .rdText(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private func save() {
            guard let amount = app.parse(owed), amount.isPositive else { problem = "Enter what you still owe."; return }
            guard rate.isEmpty || DebtTerms.rateBps(from: rate) != nil else {
                problem = "Enter the yearly rate as a percentage, e.g. 4.5, or leave it empty."; return
            }
            let bps = rate.isEmpty ? nil : DebtTerms.rateBps(from: rate)
            problem = app.attempt("Loan saved. It isn't counted as cash.") {
                try app.store.finishLoan(loan.id, name: name, owed: amount, annualRateBps: bps)
            }
        }
    }

    /// Money with a person, either way: lending, being paid back, borrowing, paying back, or letting it go.
    /// With no person given (from What happened? or +), it asks who, and a new name opens their account.
    struct LendForm: View {
        let person: LedgerAccountRecord?
        let action: LendAction
        @Environment(AppModel.self) private var app
        @State private var personId: UUID?
        @State private var newName = ""
        @State private var amount = ""
        @State private var accountId: UUID?
        @State private var date = Date()
        @State private var hasDueDate = false
        @State private var dueDate = Date()
        @State private var problem: String?
        /// Lent long ago, or borrowed and already spent: no account in the app changes
        @State private var outside = false

        private var chosen: LedgerAccountRecord? { person ?? app.record(personId) }
        /// Who can be picked: anyone for new money, only those who owe for a repayment
        private var people: [Account] {
            app.lent.filter { action == .repaid ? $0.balance > 0 : action == .payBack ? $0.youOwe : true }
        }
        private var accounts: [Account] {
            // Money going out can come off a card; money coming in lands in an account you hold
            action.isOut ? app.accounts.filter { ($0.kind.holdsMoney || $0.kind == .creditCard) && !$0.archived } : app.moneyAccounts
        }

        var body: some View {
            let balance = chosen.map { app.snapshot.balance($0.id) }
            let owed = action == .payBack ? balance?.negated : balance
            VStack(alignment: .leading, spacing: 16) {
                if person == nil {
                    Field(label: action.isOut && action == .lend ? "Who did you lend to?" : action == .borrow ? "Who lent it to you?" : "Who?") {
                        Choice(value: $personId, options: [nil] + people.map { Optional($0.id) }) { id in
                            id.flatMap { app.account($0) }.map { app.accountLabel($0.id) } ?? "Someone new"
                        }
                    }
                    if personId == nil {
                        Field(label: "Their name") {
                            TextField("e.g. Sam", text: $newName).accessibilityIdentifier("personName")
                        }
                    }
                }
                AmountBox(label: "Amount in \(app.currency)", text: $amount,
                          owed: [.repaid, .payBack, .forgive].contains(action) ? owed?.decimal : nil, identifier: "lentAmount")
                if action != .forgive {
                    Toggle(isOn: $outside.animation(.snappy)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Not through my accounts").rdText(.detail)
                            Text(outsideHint).rdText(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    .tint(Theme.primary)
                    .accessibilityIdentifier("lentOutside")
                    if !outside {
                        AccountChoice(label: action.isOut ? "From" : "Into", selection: $accountId, accounts: accounts)
                    }
                }
                Field(label: "Date") { DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden() }
                if action == .lend || action == .borrow {
                    Toggle(isOn: $hasDueDate.animation(.snappy)) {
                        Text(action == .lend ? "They'll pay it back by a date" : "I'll pay it back by a date").rdText(.detail)
                    }
                    .tint(Theme.primary)
                    if hasDueDate {
                        DatePicker("Pay back by", selection: $dueDate, in: Date()..., displayedComponents: .date).rdText(.detail)
                    }
                }
                Redesign.footnote(footnote)
                Problem(text: problem)
                Button("Save", action: save).buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("saveLent")
            }
            .onAppear {
                accountId = accounts.first { $0.id == app.store.settings.lastUsedAccountId }?.id ?? accounts.first?.id
                if person == nil { personId = people.first?.id }
                if let due = person?.owedBackBy, due >= app.today { hasDueDate = true; dueDate = due }
                if action == .forgive, let owed { amount = MoneyFormat.editable(owed) }
            }
        }

        private var outsideHint: String {
            switch action {
            case .lend: "Lent a while back, from money you don't track here"
            case .borrow: "The money is already spent, or never reached your accounts"
            case .repaid: "They paid you in cash you've spent, or into an account you don't track"
            default: "Paid from money you don't track here"
            }
        }

        private var footnote: String {
            let who = chosen.map { app.accountLabel($0.id) } ?? "they"
            if outside && action != .forgive {
                return action == .lend || action == .payBack
                    ? "Only changes what \(who) owes. Your account balances stay as they are. Pick the date it happened."
                    : "Only changes what's owed. Your account balances stay as they are. Pick the date it happened."
            }
            switch action {
            case .lend: return "Moves money from your account to what \(who) owes you. It isn't spending, and it's left out of safe to spend until it's paid back."
            case .repaid: return "Moves what they paid back into your account. It isn't income."
            case .borrow: return "The money lands in your account and becomes what you owe \(who). It isn't income, and it's left out of safe to spend."
            case .payBack: return "Moves money from your account to settle what you owe. It isn't spending."
            case .forgive: return "What they still owe becomes spending, under \(app.store.peopleCategory.name)."
            }
        }

        private func save() {
            guard let value = app.parse(amount), value.isPositive else { problem = "Enter the amount."; return }
            let name = newName.trimmingCharacters(in: .whitespaces)
            if chosen == nil && name.isEmpty { problem = "Add their name."; return }
            problem = app.attempt("Saved.") {
                let p = try chosen ?? app.store.lentAccount(named: name)
                switch action {
                case _ where outside && action != .forgive:  // a where on several patterns would only cover the last
                    let name = p.name
                    let (delta, memo): (Money, String) = switch action {
                    case .lend: (value, "Lent to \(name), not from an account")
                    case .payBack: (value, "Paid \(name) back, not from an account")
                    case .repaid: (value.negated, "Paid back by \(name), not into an account")
                    default: (value.negated, "Borrowed from \(name), not into an account")
                    }
                    try app.store.changeOwed(delta, person: p.id, date: date, memo: memo)
                case .lend, .payBack, .repaid, .borrow:
                    guard let accountId else { throw StoreError.invalid("Choose the account.") }
                    switch action {
                    case .lend: try app.store.lend(value, to: p.id, from: accountId, date: date)
                    case .payBack: try app.store.payBack(value, to: p.id, from: accountId, date: date)
                    case .repaid: try app.store.receiveRepayment(value, from: p.id, into: accountId, date: date)
                    default: try app.store.borrow(value, from: p.id, into: accountId, date: date)
                    }
                case .forgive:
                    try app.store.forgive(value, owedBy: p.id, date: date)
                }
                if action == .lend || action == .borrow { try app.store.setOwedBackBy(hasDueDate ? dueDate : nil, for: p.id) }
                // Settled in full: there's nothing left to be reminded about
                if app.store.snapshot.balance(p.id).isZero { try app.store.setOwedBackBy(nil, for: p.id) }
            }
        }
    }

    /// When a person said they'd pay back, or you said you would; nudges on Home once it passes
    struct PayBackBy: View {
        let person: LedgerAccountRecord
        @Environment(AppModel.self) private var app

        var body: some View {
            let on = Binding(get: { person.owedBackBy != nil }, set: { set($0 ? (person.owedBackBy ?? week) : nil) })
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: on.animation(.snappy)) { Text("Pay back by a date").rdText(.detail) }.tint(Theme.primary)
                if let due = person.owedBackBy {
                    DatePicker("Pay back by", selection: Binding(get: { due }, set: { set($0) }), displayedComponents: .date)
                        .rdText(.detail)
                }
            }
            .rdPanel(padding: 14)
        }

        private var week: Date { app.calendar.date(byAdding: .day, value: 7, to: app.today) ?? app.today }

        private func set(_ date: Date?) {
            app.attempt(closing: false) { try app.store.setOwedBackBy(date, for: person.id) }
                .map { app.toast = Toast(message: $0, isError: true) }
        }
    }
}
