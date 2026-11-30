import Foundation
import Testing
import NokaelCore
@testable import PersonalFinanceApp

/// Rows the running balance doubts are shown to the person and left out until they check them;
/// a statement with a few unreadable rows still opens; the report names what broke
@MainActor
struct StatementDoubtTests {
    /// Ten rows, one amount misread (2,50 instead of 25,00 would break the balance)
    static let csv = """
        Date,Details,Amount,Balance
        01/11/2026,Salary,9000.00,10000.00
        02/11/2026,Grocer,-250.00,9750.00
        03/11/2026,Taxi,-50.00,9700.00
        04/11/2026,Market,-100.00,9600.00
        05/11/2026,Water,-20.00,9580.00
        06/11/2026,Bakery,-30.00,9500.00
        07/11/2026,Fuel,-120.00,9380.00
        08/11/2026,Pharmacy,-45.00,9335.00
        09/11/2026,Cinema,-60.00,9275.00
        10/11/2026,Cafe,-25.00,9250.00
        """

    @Test func aDoubtfulRowIsLeftOutUntilChecked() throws {
        let b = try Baseline()
        let review = StatementReview(accountId: b.main.id, store: b.store)
        review.load(Self.csv, named: "s.csv")
        #expect(review.rows.count == 10)
        let doubtful = review.doubtful
        #expect(doubtful.map(\.id) == [6])
        #expect(review.doubt(about: doubtful[0]) == "The amount doesn't match the balance. A number may be misread.")
        #expect(review.skipped.contains(6))
        // The person reads 80.00 on the statement and puts it in: the balance now proves it
        review.fix(6, date: doubtful[0].date, amount: Baseline.aed(-80))
        #expect(review.rows.first { $0.id == 6 }?.verdict == .verified)
        #expect(review.doubtful.isEmpty && !review.skipped.contains(6))
    }

    @Test func anUnreadableDateOpensTheFileAndCantBeTickedUntilFixed() throws {
        let b = try Baseline()
        let review = StatementReview(accountId: b.main.id, store: b.store)
        review.load(Self.csv.replacingOccurrences(of: "04/11/2026", with: "O4/11/2O26"), named: "s.csv")
        #expect(review.error == nil && review.failure == nil)
        let row = try #require(review.rows.first { $0.id == 4 })
        #expect(row.problem == .date("O4/11/2O26"))
        #expect(!review.canTick(row))
        review.toggleAll()
        review.toggleAll()
        #expect(review.skipped.contains(4))
        #expect(ImportReport.verdictLines(review.rows).contains("Unreadable: dates in rows 4"))
    }

    @Test func theReportNamesEachKindOfBalanceDoubt() throws {
        let b = try Baseline()
        let review = StatementReview(accountId: b.main.id, store: b.store)
        review.load(Self.csv, named: "s.csv")
        #expect(ImportReport.verdictLines(review.rows) == ["Balance doubts: a digit or two off: rows 6"])
    }

    /// A reading the balance proves more of wins, however the rows were read
    @Test func readingsAreScoredByWhatTheBalanceProves() {
        let rows = StatementImport.csvRows(Self.csv)
        let all = StatementPDF.score(rows)
        #expect(all.proven == 8 && all.rows == 10 && all.checked)
        let noBalance = StatementPDF.score(rows.map { Array($0.prefix(3)) })
        #expect(noBalance.proven == 0 && !noBalance.checked)
        #expect(noBalance < all)
    }
}
