//
//  EntryChangeTests.swift
//  Nokael Money
//
//  The person decides what every entry was: money in that was money out, income that paid a loan, a loan
//  payment that was only spending. Each change can be undone, a bank message's change is remembered for the
//  next one like it, and the bank's own balance catches a misread. Names and numbers are made up.
//

import Foundation
import SwiftData
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct EntryChangeTests {
    static func aed(_ v: Decimal) -> Money { Money(v, currency: "AED") }

    final class Clock { var now = LedgerStoreTests.dubai.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 21, minute: 3))! }

    let clock = Clock()
    let container: ModelContainer
    let store: LedgerStore
    let main: LedgerAccountRecord
    let savings: LedgerAccountRecord
    let loan: LedgerAccountRecord

    init() throws {
        container = try ModelContainer(for: Schema(Schema1.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let clock = clock
        store = LedgerStore(context: container.mainContext, calendar: LedgerStoreTests.dubai, now: { clock.now })
        try store.addStarterCategories()
        let opened = clock.now.addingTimeInterval(-86400 * 30)
        main = try store.createAccount(name: "Main account", kind: .bank, opening: Self.aed(5000), openingDate: opened)
        savings = try store.createAccount(name: "Savings", kind: .savings, opening: Self.aed(1000), openingDate: opened)
        loan = try store.addAccount(name: "Home loan", kind: .loan, balance: Self.aed(20_000), openingDate: opened)
        try store.setAccountNumber(main.id, "70345126730001")
        try store.updateSettings { $0.onboardingDone = true; $0.lastUsedAccountId = main.id; $0.localeIdentifier = "en_AE" }
    }

    let loanMessage = "Dear Customer, we have received AED1500.00 payment towards LoanRecovery-EMI. This is for your information only."

    private var otherIncome: LedgerAccountRecord { store.snapshot.incomeCategories.first { $0.name == "Other income" }! }

    /// Money in, as the bank message was read before the wording fix
    private func income(_ amount: Decimal, _ memo: String = "LoanRecovery-EMI") throws -> UUID {
        try store.post(EntryFactory.income(Self.aed(amount), to: main.info, category: otherIncome.info, date: clock.now, memo: memo))
    }

    private func balance(_ a: LedgerAccountRecord) -> Money { store.snapshot.balance(a.id) }
    private func owed() -> Money { store.snapshot.owed(loan.id) }

    private func payLoan(_ id: UUID, _ amount: Decimal, interest: Decimal = 0) throws -> UUID {
        try store.change(id, to: .debtPayment(debt: loan.id, from: main.id, amount: Self.aed(amount), interest: Self.aed(interest),
                                              fees: Self.aed(0), date: clock.now))
    }

    // MARK: - Money in that paid a loan

    @Test func moneyInBecomesALoanPayment() throws {
        let id = try income(1500)
        #expect(balance(main) == Self.aed(6500))
        let paid = try payLoan(id, 1500, interest: 300)
        #expect(balance(main) == Self.aed(3500))
        #expect(owed() == Self.aed(20_000 - 1200))
        #expect(store.entryRecord(id)?.status == .void)
        #expect(store.entryRecord(paid)?.kind == .debtPayment)
        #expect(store.entryRecord(paid)?.memo == "LoanRecovery-EMI")
        #expect(store.auditTrail.contains { $0.subjectId == paid && $0.action == "entry.edited" })
    }

    @Test func undoPutsTheMoneyInBack() throws {
        let id = try income(1500)
        let paid = try payLoan(id, 1500)
        try store.undoChange(paid)
        #expect(balance(main) == Self.aed(6500))
        #expect(owed() == Self.aed(20_000))
        #expect(store.entryRecord(id)?.status == .posted)
        #expect(store.entryRecord(paid)?.status == .void)
        // Undone once is enough
        #expect(throws: StoreError.self) { try store.undoChange(paid) }
    }

    @Test func aLoanPaymentCanGoBackToPlainSpending() throws {
        let paid = try payLoan(try income(1500), 1500)
        let plain = try store.change(paid, to: .plain(keeping: main.id))
        #expect(store.entryRecord(plain)?.kind == .expense)
        #expect(store.entryRecord(plain)?.debtId == nil)
        #expect(balance(main) == Self.aed(3500))
        #expect(owed() == Self.aed(20_000))
    }

    // MARK: - Money in ⇄ money out

    @Test func flippingBothWaysKeepsTheAmountAndAccount() throws {
        let id = try income(300, "Gym refund")
        let out = try store.change(id, to: .flip)
        #expect(store.entryRecord(out)?.kind == .expense)
        #expect(balance(main) == Self.aed(4700))
        let category = store.entryRecord(out)?.lines.compactMap { store.account($0.accountId) }.first { $0.kind == .expense }
        #expect(category?.name == "Other spending")
        let back = try store.change(out, to: .flip)
        #expect(store.entryRecord(back)?.kind == .income)
        #expect(balance(main) == Self.aed(5300))
        #expect(store.entryRecord(back)?.memo == "Gym refund")
    }

    @Test func aSplitEntryCantBeFlipped() throws {
        let food = try #require(store.snapshot.expenseCategories.first { $0.name != "Other spending" })
        let other = try #require(store.snapshot.expenseCategories.first { $0.id != food.id })
        let id = try store.post(EntryFactory.expense(Self.aed(100), from: main.info,
                                                     parts: [(food.info, Self.aed(60)), (other.info, Self.aed(40))], date: clock.now))
        #expect(!store.canFlip(try #require(store.entryRecord(id))))
        #expect(throws: StoreError.self) { try store.change(id, to: .flip) }
        #expect(store.entryRecord(id)?.status == .posted)
    }

    @Test func aMoveBetweenMyAccountsCanBePlainSpending() throws {
        let moved = try store.post(EntryFactory.transfer(Self.aed(200), from: main.info, to: savings.info, date: clock.now, memo: "To savings"))
        let choices = store.plainChoices(try #require(store.entryRecord(moved)))
        #expect(choices.contains { $0.account == main.id && !$0.income })
        #expect(choices.contains { $0.account == savings.id && $0.income })
        let plain = try store.change(moved, to: .plain(keeping: main.id))
        #expect(store.entryRecord(plain)?.kind == .expense)
        #expect(balance(main) == Self.aed(4800))
        #expect(balance(savings) == Self.aed(1000))
    }

    // MARK: - Bank messages

    @Test func theBankReceivingYourLoanPaymentIsMoneyOut() async throws {
        let run = await CaptureService.runBankMessage(loanMessage, sender: nil, store: store, isPlus: true, useAI: false)
        guard case .saved(let id) = run.outcome else { Issue.record("expected saved, got \(String(describing: run.outcome))"); return }
        #expect(store.entryRecord(id)?.kind == .expense)
        #expect(balance(main) == Self.aed(3500))
    }

    @Test func theNextMessageLikeItIsSavedTheSameWayAndStillChecked() async throws {
        let first = await CaptureService.runBankMessage(loanMessage, sender: nil, store: store, isPlus: true, useAI: false)
        guard case .saved(let id) = first.outcome else { Issue.record("expected saved"); return }
        _ = try payLoan(id, 1500)
        #expect(store.settings.captureRules.count == 1)
        #expect(owed() == Self.aed(18_500))

        clock.now = clock.now.addingTimeInterval(86400 * 30)
        let next = await CaptureService.runBankMessage(loanMessage, sender: nil, store: store, isPlus: true, useAI: false)
        guard case .saved(let nextId) = next.outcome else { Issue.record("expected saved, got \(String(describing: next.outcome))"); return }
        let record = try #require(store.entryRecord(nextId))
        #expect(record.kind == .debtPayment)
        #expect(record.needsReview)
        #expect(record.reviewReason?.contains("Home loan") == true)
        #expect(owed() < Self.aed(18_500))
        #expect(balance(main) == Self.aed(2000))
    }

    @Test func undoingTheChangeForgetsIt() async throws {
        let first = await CaptureService.runBankMessage(loanMessage, sender: nil, store: store, isPlus: true, useAI: false)
        guard case .saved(let id) = first.outcome else { Issue.record("expected saved"); return }
        let paid = try payLoan(id, 1500)
        try store.undoChange(paid)
        #expect(store.settings.captureRules.isEmpty)
    }

    @Test func entriesTypedByHandAreNotRemembered() throws {
        _ = try payLoan(try income(1500), 1500)
        #expect(store.settings.captureRules.isEmpty)
    }

    @Test func rulesAreKeptInABackup() throws {
        let rule = CaptureRule(key: "loanrecoveryemi", arrivedAsIncome: true, accountId: main.id, kind: .debtPayment, otherId: loan.id)
        try store.updateSettings { $0.captureRules = [rule] }
        let dto = SettingsDTO(store.settings)
        let copy = SettingsRecord()
        dto.apply(to: copy)
        #expect(copy.captureRules == [rule])
    }

    // MARK: - The bank's own balance

    @Test func aBalanceTheAppDoesntMatchIsOnToDo() async throws {
        _ = await CaptureService.runBankMessage(
            "A Cr. transaction of AED 100.00 on your account no. XXX730001 was successful.Available balance is AED5100.00.",
            sender: nil, store: store, isPlus: true, useAI: false)
        #expect(!HomeTask.all(store.snapshot).contains { if case .bankBalance = $0 { true } else { false } })

        clock.now = clock.now.addingTimeInterval(3600)
        _ = await CaptureService.runBankMessage(
            "A Cr. transaction of AED 50.00 on your account no. XXX730001 was successful.Available balance is AED3650.00.",
            sender: nil, store: store, isPlus: true, useAI: false)
        let task = HomeTask.all(store.snapshot).first { if case .bankBalance = $0 { true } else { false } }
        guard case .bankBalance(let account, let bank, let mine)? = task else { Issue.record("expected a balance check"); return }
        #expect(account.id == main.id && bank == Self.aed(3650) && mine == Self.aed(5150))

        // Something recorded after the message: the bank's figure is no longer the newest word
        clock.now = clock.now.addingTimeInterval(3600)
        _ = try store.post(EntryFactory.expense(Self.aed(10), from: main.info,
                                                category: store.snapshot.expenseCategories[0].info, date: clock.now, memo: "Coffee"))
        #expect(!HomeTask.all(store.snapshot).contains { if case .bankBalance = $0 { true } else { false } })
    }
}
