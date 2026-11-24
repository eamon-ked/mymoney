//
//  OweLinkFlowTests.swift
//  Nokael Money
//
//  A reminder link, from the sender's message to the receiver's app: the link opens the right screen,
//  and adding it, then a newer reminder, leaves the right total without touching account balances.
//  Made-up people and amounts only.
//

import Foundation
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct OweLinkFlowTests {
    @Test func theLinkOpensTheAddScreen() throws {
        let link = OweLink(amount: 300, currency: "AED", name: "Rania")
        #expect(AppRoute(url: link.url) == .owe(link))
        #expect(AppRoute(url: link.appURL) == .owe(link))
        #expect(AppRoute(url: WidgetLink.bills.url) == .bills)
    }

    @Test func addingThenANewerReminderKeepsOneTotal() throws {
        let b = try Baseline()
        let before = b.bal(b.main)
        let person = try b.store.lentAccount(named: "Rania")
        func owe() -> Decimal { max(-b.s.balance(person.id).decimal, 0) }

        guard case .add(let first) = OweLink.change(owedNow: owe(), linkSays: 300) else { Issue.record("expected add"); return }
        try b.store.changeOwed(Baseline.aed(first).negated, person: person.id, date: b.store.now(), memo: "Owed to Rania, from their reminder")
        #expect(owe() == 300)

        // Paid some back outside the app; the next reminder says 200
        guard case .lower(let less) = OweLink.change(owedNow: owe(), linkSays: 200) else { Issue.record("expected lower"); return }
        try b.store.changeOwed(Baseline.aed(less), person: person.id, date: b.store.now(), memo: "Lowered to match Rania's reminder")
        #expect(owe() == 200)
        #expect(OweLink.change(owedNow: owe(), linkSays: 200) == .same)
        #expect(b.bal(b.main) == before)
    }
}

@MainActor
struct SharedBudgetFlowTests {
    @Test func aBudgetLinkOpensTheSaveScreen() {
        let link = BudgetLink(from: "Ana", currency: "AED", month: "2026-12", lines: [.init(name: "Groceries", amount: 900)])
        #expect(AppRoute(url: link.url) == .budget(link))
        #expect(AppRoute(url: link.appURL) == .budget(link))
    }

    @Test func savingSetsMatchingCategoriesAndAddsNewOnes() throws {
        let b = try Baseline()
        let month = b.s.monthKey
        let mine = b.s.expenseCategories.filter { !$0.archived }
        let first = try #require(mine.first)
        let link = BudgetLink(from: "Ana", currency: "AED", month: month,
                              lines: [.init(name: first.name.uppercased(), amount: 700), .init(name: "Gym and swimming", amount: 150)])
        let matches = link.matches(to: mine.map { ($0.id, $0.name, b.s.budget.allocated($0.id, month: month).decimal) })
        #expect(matches.first?.categoryId == first.id && matches.last?.isNew == true)
        for m in matches {
            let id = try m.categoryId ?? b.store.createCategory(name: m.line.name, kind: .expense, group: "Everyday").id
            try b.store.setAllocation(Baseline.aed(m.line.amount), categoryId: id, month: month)
        }
        #expect(b.s.budget.allocated(first.id, month: month) == Baseline.aed(700))
        let gym = try #require(b.s.expenseCategories.first { $0.name == "Gym and swimming" })
        #expect(b.s.budget.allocated(gym.id, month: month) == Baseline.aed(150))
    }
}

@MainActor
struct ReceivedBudgetFlowTests {
    @Test func keptBudgetsLeaveYourOwnAloneAndComeBackWithABackup() throws {
        let b = try Baseline()
        let month = b.s.monthKey
        let before = b.s.expenseCategories.map { b.s.budget.allocated($0.id, month: month) }
        let link = BudgetLink(from: "Wanjiru", currency: "AED", month: month, lines: [.init(name: "School fees", amount: 2000)])
        let file = ReceivedBudgetFile.app
        #expect(file.url == nil)   // tests keep them in memory only
        try file.save(ReceivedBudget.keeping(ReceivedBudget(link: link, receivedAt: b.store.now()), in: []))
        // Your own budget is untouched
        #expect(b.s.expenseCategories.map { b.s.budget.allocated($0.id, month: month) } == before)
        #expect(!b.s.expenseCategories.contains { $0.name == "School fees" })

        let data = try b.store.backupData()
        try file.save([])
        _ = try b.store.restore(try LedgerStore.readBackup(data))
        #expect(file.load().map(\.from) == ["Wanjiru"])
        try file.save([])
    }
}
