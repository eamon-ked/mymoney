import Foundation
import Testing
@testable import NokaelCore

/// A bank saying it "received" your payment, remembered choices, and the bank's own balance. Made-up details.
struct EntryChangeCoreTests {
    let cal = Fixture.dubai
    let arrived = Fixture.dubai.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 21, minute: 3))!

    func capture(_ text: String, currency: String = "AED") throws -> Capture {
        try #require(AlertParser.examine(text, homeCurrency: currency, date: arrived, calendar: cal).capture, "\(text)")
    }

    // MARK: - The bank received your payment: money out

    @Test func aLoanPaymentTheBankReceivedIsMoneyOut() throws {
        let c = try capture("Dear Customer, we have received AED1234.00 payment towards LoanRecovery-EMI. This is for your information only.")
        #expect(c.direction == .spent)
        #expect(c.amount == Money(1234, currency: "AED"))
        #expect(c.merchant == "LoanRecovery-EMI")
    }

    @Test func otherWaysBanksSayTheyGotYourPayment() throws {
        #expect(try capture("We have received your payment of USD 250.00 for your card ending 4321. Thank you.", currency: "USD").direction == .spent)
        #expect(try capture("Your payment of EUR 90.00 towards your credit card has been received.", currency: "EUR").direction == .spent)
    }

    @Test func moneySomeonePaidYouIsStillMoneyIn() throws {
        #expect(try capture("You have received a payment of AED 100.00 from Sam Lee to your account XXX123401.").direction == .received)
        #expect(try capture("AED 500.00 received from JOHN DOE. Available balance AED 900.00").direction == .received)
        #expect(try capture("Your salary AED12000.00 has been credited to your account no. XXX123401.").direction == .received)
        #expect(try capture("Payment received: GBP 40.00 from Alex towards dinner.", currency: "GBP").direction == .received)
    }

    // MARK: - Remembered choices

    @Test func aRuleKeyIgnoresCaseSpacesDigitsAndAccents() {
        #expect(CaptureRule.key("LoanRecovery-EMI") == "loanrecoveryemi")
        #expect(CaptureRule.key("LOANRECOVERY EMI 0425") == "loanrecoveryemi")
        #expect(CaptureRule.key("Café Été") == CaptureRule.key("cafe ete"))
        #expect(CaptureRule.key("A1") == nil)
        #expect(CaptureRule.key("") == nil)
    }

    @Test func aRuleMatchesOnlyTheSameMessageDirectionAndAccount() {
        let account = UUID(), other = UUID(), loan = UUID()
        let rule = CaptureRule(key: "loanrecoveryemi", arrivedAsIncome: true, accountId: account, kind: .debtPayment, otherId: loan)
        let rules = [rule]
        #expect(CaptureRule.match(memo: "LoanRecovery-EMI", income: true, accountId: account, in: rules) == rule)
        #expect(CaptureRule.match(memo: "LoanRecovery-EMI", income: false, accountId: account, in: rules) == nil)
        #expect(CaptureRule.match(memo: "LoanRecovery-EMI", income: true, accountId: other, in: rules) == nil)
        #expect(CaptureRule.match(memo: "Salary", income: true, accountId: account, in: rules) == nil)
    }

    @Test func learningReplacesAndForgettingRemoves() {
        let account = UUID()
        let first = CaptureRule(key: "gym", arrivedAsIncome: false, accountId: account, kind: .flip, otherId: nil)
        let second = CaptureRule(key: "gymx", arrivedAsIncome: false, accountId: account, kind: .flip, otherId: nil)
        let changed = CaptureRule(key: "gym", arrivedAsIncome: false, accountId: account, kind: .transfer, otherId: UUID())
        var rules = CaptureRule.learning(first, in: [])
        rules = CaptureRule.learning(second, in: rules)
        rules = CaptureRule.learning(changed, in: rules)
        #expect(rules.count == 2 && rules.last == changed)
        rules = CaptureRule.forgetting(key: "gym", income: false, accountId: account, in: rules)
        #expect(rules == [second])
    }

    @Test func onlyTheNewestRulesAreKept() {
        var rules: [CaptureRule] = []
        for i in 0..<(CaptureRule.most + 5) {
            rules = CaptureRule.learning(CaptureRule(key: "shop\(String(repeating: "x", count: i))", arrivedAsIncome: false,
                                                     accountId: UUID(), kind: .flip, otherId: nil), in: rules)
        }
        #expect(rules.count == CaptureRule.most)
    }

    // MARK: - The bank's own balance

    @Test func aGapOfAWholeUnitOrMoreIsReported() {
        let usd = { (v: Decimal) in Money(v, currency: "USD") }
        #expect(BankBalanceCheck.gap(bank: usd(6629.98), app: usd(12410.98)) == usd(-5781))
        #expect(BankBalanceCheck.gap(bank: usd(100), app: usd(99.50)) == nil)
        #expect(BankBalanceCheck.gap(bank: usd(100), app: usd(100)) == nil)
        #expect(BankBalanceCheck.gap(bank: usd(101), app: usd(100)) == usd(1))
        #expect(BankBalanceCheck.gap(bank: usd(100), app: Money(1, currency: "EUR")) == nil)
    }
}

/// A bank's "your salary has been credited" message says what it is, even with no payer named. Made-up details.
struct SalaryMessageTests {
    @Test func aSalaryMessageIsCalledSalary() throws {
        let cal = Fixture.dubai
        let arrived = cal.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 14, minute: 12))!
        let text = "Your Salary AED8500.00 has been credited to your account no. XXX123401 on 07 Nov 2026 02:12PM. The available balance is AED9100.25."
        let c = try #require(AlertParser.examine(text, homeCurrency: "AED", date: arrived, calendar: cal).capture)
        #expect(c.direction == .received)
        #expect(c.merchant == "Salary")
    }
}
