//
//  RedesignRepair.swift
//  Nokael Money
//
//  Putting things right after a mistake: everything deleted or stopped in one list,
//  each one able to come back, and a check of each account against the bank that
//  looks for the deleted payments explaining any difference.
//

import SwiftUI
import NokaelCore

extension Redesign {
    /// Deleted payments, archived accounts, stopped bills, released savings and turned-off
    /// categories, newest first, grouped by the day they went. Payments merged into another are
    /// listed apart, with what they were merged into, since their money still counts there.
    struct RecentlyDeletedPage: View {
        @Environment(AppModel.self) private var app
        @State private var lookAlike: LookAlike?
        @State private var pending: Item?
        @State private var pendingDay: [UUID]?

        struct LookAlike: Identifiable {
            let id: UUID
            let other: String
        }

        enum Kind { case entry, account, bill, goal, category }

        struct Item: Identifiable {
            let id: UUID
            let kind: Kind
            let title: String
            let detail: String
            let amount: Money?
            let date: Date
        }

        var body: some View {
            let items = gather()
            let merged = app.store.mergedEntries.prefix(30)
            let cal = app.snapshot.calendar
            let days = Dictionary(grouping: items) { cal.startOfDay(for: $0.date) }
            Redesign.footnote("Things you delete or stop are kept here, so you can bring them back.")
                .padding(.bottom, 16)
                .confirmationDialog(pending.map { "Bring back \($0.title)?" } ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                    titleVisibility: .visible, presenting: pending) { item in
                    Button("Bring back") { restore(item) }
                    Button("Cancel", role: .cancel) {}
                } message: { item in Text(effect(of: item)) }
                .confirmationDialog(pendingDay.map { "Bring back \($0.count) payments?" } ?? "", isPresented: Binding(get: { pendingDay != nil }, set: { if !$0 { pendingDay = nil } }),
                                    titleVisibility: .visible, presenting: pendingDay) { ids in
                    Button("Bring back all \(ids.count)") { restoreAll(ids) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("They'll count in your balances again. Any that look saved already stay here for you to check.")
                }
                .confirmationDialog("This may be saved already", isPresented: Binding(get: { lookAlike != nil }, set: { if !$0 { lookAlike = nil } }),
                                    titleVisibility: .visible, presenting: lookAlike) { pending in
                    Button("Bring it back anyway") { bringBack(pending.id) }
                    Button("Leave it", role: .cancel) {}
                } message: { pending in
                    Text("\(pending.other) has the same amount, a few days apart. Bringing this back could count it twice.")
                }
            if items.isEmpty && merged.isEmpty { EmptyNote(text: "Nothing deleted.") }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                let list = days[day]!.sorted { $0.date > $1.date }
                let entries = list.filter { $0.kind == .entry }.map(\.id)
                HStack(alignment: .firstTextBaseline) {
                    Redesign.overline(app.fullDay(day))
                    Spacer()
                    if entries.count > 1 {
                        Button("Bring back all \(entries.count)") { pendingDay = entries }
                            .rdText(.caption).foregroundStyle(Theme.primary)
                            .accessibilityIdentifier("restoreDay")
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        row(item)
                        if i < list.count - 1 { Redesign.hairline }
                    }
                }
                .rdPanel(padding: 14)
                .padding(.bottom, 20)
            }
            if !merged.isEmpty {
                Redesign.overline("Merged")
                Redesign.footnote("Saved twice, so joined into one. Tap one to see it.")
                    .padding(.bottom, 8)
                VStack(spacing: 0) {
                    ForEach(Array(merged.enumerated()), id: \.element.record.id) { i, pair in
                        mergedRow(pair.record, into: pair.removal.linked)
                        if i < merged.count - 1 { Redesign.hairline }
                    }
                }
                .rdPanel(padding: 14)
            }
        }

        private func row(_ item: Item) -> some View {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(private: item.title).rdText(.detail)
                    Text(private: item.detail).rdText(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                if let amount = item.amount {
                    Text(private: app.money(amount)).rdText(.detail).monospacedDigit()
                }
                Button("Bring back") { pending = item }
                    .rdText(.caption).foregroundStyle(Theme.primary)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("restore-\(item.id)")
            }
            .padding(.vertical, 10)
        }

        /// "Carrefour, 21 Nov · merged into Carrefour Hyper, 21 Nov", opening the hidden one's page
        private func mergedRow(_ record: EntryRecord, into linked: UUID?) -> some View {
            let other = linked.flatMap { app.store.entryRecord($0) }
            let side = record.lines.first { app.snapshot.account($0.accountId)?.kind.isBalanceSheet == true }
            return Button { app.open(.transaction(record.id)) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(private: app.hidesDetails ? "Payment" : record.memo).rdText(.detail)
                        Text(private: other.map { "\(app.day(record.date)) · merged into \(app.hidesDetails ? "another" : "\u{201C}\($0.memo)\u{201D}"), \(app.day($0.date))" }
                             ?? "\(app.day(record.date)) · merged")
                            .rdText(.caption).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    if let side {
                        Text(private: app.money(Money(minorUnits: side.minorUnits, currency: side.currency))).rdText(.detail).monospacedDigit()
                            .foregroundStyle(Theme.muted)
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Theme.muted.opacity(0.7))
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("merged-\(record.id)")
        }

        /// What bringing something back will do, said before it's done
        private func effect(of item: Item) -> String {
            switch item.kind {
            case .entry: "It will count in your balances again, as it did before it was deleted."
            case .account: "It will show with your accounts again, and count in your totals."
            case .bill: "Its next dates will be planned again from today. Past ones aren't added."
            case .goal: "This money will be set aside again, and won't count in Safe to spend."
            case .category: "It will show in your budget and on the add screen again."
            }
        }

        private func gather() -> [Item] {
            let s = app.snapshot
            let hide = app.hidesDetails
            var items: [Item] = app.store.restorableEntries.map { record in
                let side = record.lines.first { s.account($0.accountId)?.kind.isBalanceSheet == true }
                let account = side.map { app.accountLabel($0.accountId) } ?? ""
                return Item(id: record.id, kind: .entry, title: hide ? "Payment" : record.memo,
                            detail: "\(app.day(record.date)) · \(account)",
                            amount: side.map { Money(minorUnits: $0.minorUnits, currency: $0.currency) },
                            date: record.updatedAt)
            }
            items += s.archivedAccounts.map {
                Item(id: $0.id, kind: .account, title: app.accountLabel($0.id), detail: "Account", amount: nil, date: $0.updatedAt)
            }
            items += app.store.fetch(PlannedItemRecord.self).filter(\.archived).map {
                Item(id: $0.id, kind: .bill, title: hide ? "Bill" : $0.name,
                     detail: $0.directionRaw == Direction.inflow.rawValue ? "Expected income, stopped" : "Bill, stopped",
                     amount: nil, date: $0.updatedAt)
            }
            items += app.store.fetch(ReserveRecord.self).filter(\.archived).map {
                Item(id: $0.id, kind: .goal, title: hide ? "Savings" : $0.name, detail: "Savings released",
                     amount: Money(minorUnits: $0.minorUnits, currency: $0.currency), date: $0.updatedAt)
            }
            items += s.accountRecords.filter { $0.kind.isCategory && !$0.isSystem && $0.archived }.map {
                Item(id: $0.id, kind: .category, title: $0.name, detail: "Category, turned off", amount: nil, date: $0.updatedAt)
            }
            return items
        }

        private func restore(_ item: Item) {
            let store = app.store
            switch item.kind {
            case .entry:
                if let other = store.alreadyRecorded(like: item.id) {
                    lookAlike = LookAlike(id: item.id, other: app.hidesDetails ? "A payment on \(app.day(other.date))"
                                          : "\u{201C}\(other.memo)\u{201D} on \(app.day(other.date))")
                } else {
                    bringBack(item.id)
                }
            case .account:
                report(app.attempt("Account brought back.", closing: false) {
                    guard let record = store.account(item.id) else { throw StoreError.notFound }
                    try store.updateAccount(record) { $0.archived = false }
                })
            case .bill:
                report(app.attempt("Started again.", closing: false) { try store.restartPlannedItem(item.id) })
            case .goal:
                report(app.attempt("Put aside again.", closing: false) { try store.restoreReserve(item.id) })
            case .category:
                report(app.attempt("Category turned back on.", closing: false) { try store.setCategoryInUse(item.id, true) })
            }
        }

        private func bringBack(_ id: UUID) {
            report(app.attempt("Brought back.", closing: false, undo: { [store = app.store] in try store.void(id) }) {
                try app.store.restore(id)
            })
        }

        private func restoreAll(_ ids: [UUID]) {
            var result = (restored: 0, skipped: 0)
            report(app.attempt(closing: false, saying: {
                result.skipped == 0 ? "Brought back \(result.restored)."
                    : "Brought back \(result.restored). \(result.skipped) may be saved already, so they're still here to check."
            }) { result = try app.store.restore(ids) })
        }

        private func report(_ problem: String?) {
            if let problem { app.toast = Toast(message: problem, isError: true) }
        }
    }

    /// Each account checked against what the bank says; a difference is explained by deleted
    /// payments where possible, then by a statement, and only then recorded as a correction
    struct PutRightPage: View {
        @Environment(AppModel.self) private var app
        @State private var typed: [UUID: String] = [:]

        var body: some View {
            let s = app.snapshot
            let accounts = s.accounts.filter { $0.kind != .lent && $0.kind != .loan && $0.kind != .investment && $0.kind != .otherAsset }
            if let problem = app.store.healthProblem() {
                Label(problem, systemImage: "exclamationmark.triangle").rdText(.detail).foregroundStyle(Theme.destructive)
                    .padding(.bottom, 16)
            }
            Redesign.footnote("Enter the actual balance of each account. Check your bank or lender app, or count your cash. We'll look for deleted payments that explain any difference.")
                .padding(.bottom, 16)
            ForEach(accounts) { account in
                AccountCheck(account: account, text: Binding(get: { typed[account.id] ?? "" }, set: { typed[account.id] = $0 }))
                    .padding(.bottom, 16)
            }
            let done = accounts.filter { gap($0) == .some(0) }.count
            if !accounts.isEmpty && done == accounts.count {
                Label(accounts.count == 1 ? "Your account matches your bank." : "All \(accounts.count) accounts match your bank.",
                      systemImage: "checkmark.seal").rdText(.detail).foregroundStyle(Theme.primary)
                    .accessibilityIdentifier("allMatch")
            }
        }

        private func gap(_ account: LedgerAccountRecord) -> Int64? {
            AccountCheck.gap(account, typed: typed[account.id] ?? "", app: app)
        }
    }

    struct AccountCheck: View {
        let account: LedgerAccountRecord
        @Binding var text: String
        @Environment(AppModel.self) private var app
        @State private var confirming: [UUID]?

        /// What the bank has less what's recorded here, in minor units (as the ledger keeps it)
        @MainActor static func gap(_ account: LedgerAccountRecord, typed: String, app: AppModel) -> Int64? {
            guard let value = app.parse(typed) else { return nil }
            let bank = account.kind.isLiability ? value.magnitude.negated : value
            return (bank - app.snapshot.balance(account.id)).minorUnits
        }

        var body: some View {
            let here = app.snapshot.balance(account.id)
            let liability = account.kind.isLiability
            let gap = Self.gap(account, typed: text, app: app)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(private: app.accountLabel(account.id)).rdText(.detailStrong)
                    Spacer()
                    if gap == 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.primary) }
                }
                DetailRow(label: liability ? "Owed, as saved here" : "Saved here", value: app.money(liability ? here.negated : here))
                AmountBox(label: liability ? "Owed, says your bank" : "Your bank says", text: $text)
                    .accessibilityIdentifier("bank-\(account.id)")
                if let gap, gap != 0 { difference(gap) }
            }
            .rdPanel(padding: 14)
        }

        @ViewBuilder private func difference(_ gap: Int64) -> some View {
            let store = app.store
            let candidates = store.restorableEntries.compactMap { record -> (id: UUID, minor: Int64)? in
                record.lines.first { $0.accountId == account.id }.map { (record.id, $0.minorUnits) }
            }
            let found = GapFinder.explain(gap: gap, candidates: candidates) ?? []
            Text("Different by \(app.money(Money(minorUnits: abs(gap), currency: app.currency)))")
                .rdText(.detail).foregroundStyle(Theme.muted)
            if !found.isEmpty {
                Text(found.count == 1 ? "This deleted payment explains it:" : "These \(found.count) deleted payments explain it:")
                    .rdText(.detail)
                ForEach(found, id: \.self) { id in
                    if let record = store.entryRecord(id), let line = record.lines.first(where: { $0.accountId == account.id }) {
                        HStack {
                            Text(private: app.hidesDetails ? "Payment" : record.memo)
                            Spacer()
                            Text(app.day(record.date)).foregroundStyle(Theme.muted)
                            Text(private: app.money(Money(minorUnits: line.minorUnits, currency: line.currency))).monospacedDigit()
                        }
                        .rdText(.caption)
                    }
                }
                Button(found.count == 1 ? "Bring it back" : "Bring them back") { confirming = found }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("bringBack-\(account.id)")
                .confirmationDialog(found.count == 1 ? "Bring back this payment?" : "Bring back these \(found.count) payments?",
                                    isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                    titleVisibility: .visible, presenting: confirming) { ids in
                    Button("Bring back") { bringBack(ids) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("\(app.accountLabel(account.id)) will then match what your bank says.")
                }
            } else {
                Text("No deleted payments explain this difference. Import a statement or save a correction.")
                    .rdText(.caption).foregroundStyle(Theme.muted)
                Button("Import a statement") {
                    app.freeImportFor = account.id
                    app.open(.importStatement(account.id))
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Add the difference") { app.open(.reconcile(account.id)) }
                    .buttonStyle(QuietButtonStyle())
            }
        }

        private func bringBack(_ ids: [UUID]) {
            let store = app.store
            var result = (restored: 0, skipped: 0)
            if let problem = app.attempt(closing: false, saying: {
                result.skipped == 0 ? "Brought back." : "\(result.skipped) may be saved already. See Recently deleted."
            }, { result = try store.restore(ids) }) {
                app.toast = Toast(message: problem, isError: true)
            }
        }
    }
}
