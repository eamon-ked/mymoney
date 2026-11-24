//
//  RedesignSharedBudget.swift
//  Nokael Money
//
//  Sharing a month's budget with someone you plan with, and saving or ignoring one shared with you.
//  The budget travels in a link (see BudgetLink); nothing goes through a server.
//

import SwiftUI
import NokaelCore

extension Redesign {
    /// What a category counts as planned when shared: the person's own plan plus its bills, so the other
    /// side sees the same number this Budget shows. Money carried in from last month isn't part of a plan.
    static func sharedPlan(_ c: Category) -> Decimal { c.allocated + c.fromBills }

    /// "Share this budget" on Budget: opens the list to choose what to share
    struct ShareBudget: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            Button { app.open(.shareBudget(month: app.month, only: nil)) } label: {
                Label("Share this budget", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityIdentifier("shareBudget")
        }
    }

    /// Choose which categories go in the shared budget: all of them, or only some. A long press on one
    /// category in Budget opens this with just that one ticked.
    struct ShareBudgetPicker: View {
        let month: String
        let only: UUID?
        @Environment(AppModel.self) private var app
        @State private var picked: Set<UUID> = []
        @State private var loaded = false

        private var planned: [Category] { app.categories(in: month).filter { !$0.archived && Redesign.sharedPlan($0) > 0 } }
        private var monthName: String {
            (BudgetMonth.start(of: month, calendar: app.calendar) ?? app.today).formatted(.dateTime.month(.wide).year())
        }
        private var link: BudgetLink {
            BudgetLink(from: app.store.settings.displayName, currency: app.currency, month: month,
                       lines: planned.filter { picked.contains($0.id) }.map { .init(name: $0.name, amount: Redesign.sharedPlan($0)) })
        }

        var body: some View {
            let all = planned
            VStack(alignment: .leading, spacing: 16) {
                Text("Choose what to share from \(monthName).").rdText(.detail).foregroundStyle(Theme.muted)
                HStack {
                    Button(picked.count == all.count ? "Untick all" : "Tick all") {
                        picked = picked.count == all.count ? [] : Set(all.map(\.id))
                    }
                    .rdText(.captionStrong).foregroundStyle(Theme.primary).buttonStyle(.plain)
                    .accessibilityIdentifier("tickAllShared")
                    Spacer()
                    Text("\(picked.count) of \(all.count) chosen").rdText(.caption).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    ForEach(all) { c in
                        Button {
                            if picked.contains(c.id) { picked.remove(c.id) } else { picked.insert(c.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: picked.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(picked.contains(c.id) ? Theme.primary : Theme.muted)
                                Text(c.name).rdText(.detail)
                                Spacer()
                                Text(app.money(Redesign.sharedPlan(c), revealed: true)).rdText(.detail).monospacedDigit()
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(c.id) ? .isSelected : [])
                        if c.id != all.last?.id { Redesign.hairline }
                    }
                }
                .rdPanel(padding: 14)
                if picked.isEmpty {
                    Redesign.footnote("Tick at least one category to share.")
                } else {
                    let chosen = link
                    Redesign.footnote("Total shared: \(app.money(chosen.total, revealed: true)). They can keep it as yours, add it to their budget, or ignore it.")
                    ShareLink(item: message(chosen), subject: Text("My budget for \(monthName)")) {
                        Text(picked.count == all.count ? "Share the whole budget" : "Share \(picked.count) \(picked.count == 1 ? "category" : "categories")")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("sendSharedBudget")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                picked = only.map { [$0] } ?? Set(planned.map(\.id))
            }
        }

        private func message(_ link: BudgetLink) -> String {
            let list = link.lines.map { "\($0.name): \(app.money($0.amount, revealed: true))" }.joined(separator: "\n")
            let total = link.lines.count > 1 ? "\n\nTotal: \(app.money(link.total, revealed: true))" : ""
            return "My budget for \(monthName):\n\n\(list)\(total)\n\n"
                + "Tap to save it in your Nokael Money: \(link.url.absoluteString)"
        }
    }

    /// Opened from a shared budget link: shows each line against your own categories, then saves it or not
    struct SharedBudgetForm: View {
        let link: BudgetLink
        /// Set when opened from Shared with you: it's already kept, so it can be removed instead of ignored
        var kept: ReceivedBudget? = nil
        @Environment(AppModel.self) private var app
        @State private var month = ""
        @State private var merging = false
        @State private var problem: String?

        private var sameCurrency: Bool { link.currency == app.currency }
        private var who: String { link.from.isEmpty ? "Someone" : link.from }

        private func monthName(_ key: String) -> String {
            (BudgetMonth.start(of: key, calendar: app.calendar) ?? app.today).formatted(.dateTime.month(.wide).year())
        }

        /// This month and the next two, plus the month it was made for if that's one of them or later
        private var months: [String] {
            var list = (0...2).map { BudgetMonth.adding($0, to: app.snapshot.monthKey, calendar: app.calendar) }
            if link.month > list.last!, !list.contains(link.month) { list.append(link.month) }
            return list
        }

        private var matches: [BudgetLink.Match] {
            let mine = app.categories(in: month.isEmpty ? app.month : month).filter { !$0.archived }
            return link.matches(to: mine.map { ($0.id, $0.name, Redesign.sharedPlan($0)) })
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(kept == nil ? "\(who) shared a budget for \(monthName(link.month))." : "\(who)'s budget for \(monthName(link.month)).")
                        .rdText(.title)
                    Text(merging ? "Add it to your own budget. Choose the month. \(who)'s budget stays here as they shared it."
                         : kept == nil ? "Keep it as \(who)'s budget, add it to yours, or ignore it. Nothing changes until you choose."
                         : kept?.addedTo.map { "This is \(who)'s budget as they shared it. You added it to your budget for \(monthName($0)). Changes you make to your budget don't change this." }
                            ?? "This is \(who)'s budget. It doesn't change yours.")
                        .rdText(.detail).foregroundStyle(Theme.muted)
                }
                if merging {
                    Field(label: "Add it to my budget for") {
                        Choice(value: $month, options: months) { monthName($0) }
                    }
                }
                DetailCard {
                    ForEach(matches, id: \.line.name) { m in
                        DetailRow(label: m.line.name + (merging && m.isNew ? " (new)" : ""), value: amount(m.line.amount))
                    }
                    DetailRow(label: "Total", value: amount(link.total))
                }
                if merging {
                    if !sameCurrency {
                        Redesign.explainer("These amounts are in \(link.currency). Your app uses \(app.currency), so the same numbers are saved in \(app.currency). Change any that are wrong in Budget.")
                    }
                    Redesign.footnote(footnote)
                    Problem(text: problem)
                    Button("Add to my budget", action: save)
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("saveSharedBudget")
                    Button("Back") { withAnimation(.snappy) { merging = false } }
                        .buttonStyle(QuietButtonStyle())
                } else {
                    Problem(text: problem)
                    if kept == nil {
                        Button("Keep as \(who)'s budget", action: keep)
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("keepSharedBudget")
                        Redesign.footnote("Kept apart from yours, under Shared with you on Budget. Your budget doesn't change.")
                    }
                    Button("Add to my budget…") { withAnimation(.snappy) { merging = true } }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityIdentifier("mergeSharedBudget")
                    if let kept {
                        Button(role: .destructive) { remove(kept) } label: { Text("Remove \(who)'s budget").foregroundStyle(Theme.destructive) }
                            .buttonStyle(QuietButtonStyle())
                            .accessibilityIdentifier("removeSharedBudget")
                        if kept.addedTo != nil {
                            Redesign.footnote("Removing it only takes it off this list. Your budget stays as it is.")
                        }
                    } else {
                        Button("Ignore") { app.close() }
                            .buttonStyle(QuietButtonStyle())
                            .accessibilityIdentifier("ignoreSharedBudget")
                    }
                }
            }
            .onAppear { if month.isEmpty { month = months.contains(link.month) ? link.month : app.snapshot.monthKey } }
        }

        private func keep() {
            do {
                _ = try app.keepReceived(link)
                app.close()
                app.go(.budget)
                app.toast = Toast(message: "Kept as \(who)'s budget. Find it under Shared with you on Budget.")
            } catch {
                problem = "It couldn't be kept. Try again."
            }
        }

        private func remove(_ kept: ReceivedBudget) {
            do {
                try app.removeReceived(kept.id)
                app.close()
                app.toast = Toast(message: "\(who)'s budget removed.")
            } catch {
                problem = "It couldn't be removed. Try again."
            }
        }

        private func amount(_ value: Decimal) -> String {
            sameCurrency ? app.money(value) : MoneyFormat.string(Money(value, currency: link.currency))
        }

        private var footnote: String {
            let new = matches.filter(\.isNew).count
            let changed = matches.filter { !$0.isNew && $0.plannedNow != $0.line.amount }.count
            var parts = ["Sets these categories for \(monthName(month)). Your other categories stay as they are."]
            if changed > 0 { parts.append("\(changed) of your categories will change.") }
            if new > 0 { parts.append("\(new) new \(new == 1 ? "category is" : "categories are") added.") }
            let ids = Set(matches.compactMap(\.categoryId))
            if app.categories(in: month.isEmpty ? app.month : month).contains(where: { ids.contains($0.id) && $0.carriedIn != 0 }) {
                parts.append("Money left over from last month is still added on top.")
            }
            return parts.joined(separator: " ")
        }

        private func save() {
            let target = month.isEmpty ? app.snapshot.monthKey : month
            let group = app.snapshot.expenseCategoryGroups.first?.name ?? "Everyday"
            let saved = matches
            problem = app.attempt("Budget saved for \(monthName(target)).") {
                for m in saved {
                    let id = try m.categoryId ?? app.store.createCategory(name: m.line.name, kind: .expense, group: group).id
                    // Bills already add to a category's budget; plan the rest so Budget shows the shared amount
                    let bills = app.categories(in: target).first { $0.id == id }?.fromBills ?? 0
                    try app.store.setAllocation(app.money(from: max(0, m.line.amount - bills)), categoryId: id, month: target)
                }
            }
            if problem == nil {
                app.month = target
                // Keep the breakdown as they shared it, so it can still be looked at after your budget changes
                if (try? app.keepReceived(link, addedTo: target)) != nil {
                    app.toast = Toast(message: "Added to your budget for \(monthName(target)). \(who)'s budget stays under Shared with you.")
                }
            }
        }
    }
}

extension ReceivedBudgetFile {
    /// The app's file, kept beside the money data. Demos, UI tests and unit tests keep them only in memory,
    /// so they never touch a real person's list.
    static let app: ReceivedBudgetFile = {
        let args = CommandLine.arguments
        let testing = args.contains("-uiTesting") || args.contains("-demoData")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard !testing else { return ReceivedBudgetFile(url: nil) }
        let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSummary.appGroup)?
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return ReceivedBudgetFile(url: folder?.appendingPathComponent("received-budgets.json"))
    }()
}

extension Redesign {
    /// "Shared with you" at the end of Budget: other people's budgets, kept as theirs. Only shown when there are some.
    struct ReceivedBudgetsSection: View {
        @Environment(AppModel.self) private var app

        var body: some View {
            let list = app.receivedBudgets
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shared with you").rdText(.section)
                    Text("Other people's budgets. They don't change yours.").rdText(.caption).foregroundStyle(Theme.muted)
                    Divided(items: list) { kept in
                        Button { app.open(.receivedBudget(kept.id)) } label: {
                            HStack(spacing: 12) {
                                IconBox(symbol: "person.2", tone: .cool, small: true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(kept.title)'s budget").rdText(.detailStrong)
                                    Text(monthName(kept.month) + (kept.addedTo == nil ? "" : " · Added to your budget"))
                                        .rdText(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Text(kept.currency == app.currency ? app.money(kept.total) : MoneyFormat.string(Money(kept.total, currency: kept.currency)))
                                    .rdText(.detail).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.muted)
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("receivedBudget")
                    }
                }
            }
        }

        private func monthName(_ key: String) -> String {
            (BudgetMonth.start(of: key, calendar: app.calendar) ?? app.today).formatted(.dateTime.month(.wide).year())
        }
    }
}
