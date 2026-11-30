import Foundation
import Testing
@testable import NokaelCore

/// The running balance as the judge of each row, and a few unreadable rows sent to the person
/// instead of sinking the whole file. Euro statements with comma decimals, so nothing assumes AED.
struct StatementVerdictTests {
    let cal = Fixture.dubai
    func eur(_ v: Decimal) -> Money { Money(v, currency: "EUR") }
    let columns = StatementColumns(date: 0, description: 1, amount: 2, balance: 3)

    @Test func eachKindOfBreakIsNamed() throws {
        let csv = """
        Datum;Omschrijving;Bedrag;Saldo
        01/10/2026;Salaris;500,00;1.500,00
        02/10/2026;Winkel;-100,00;1.400,00
        03/10/2026;Terugbetaling;-50,00;1.450,00
        04/10/2026;Huur;-300,00;1.150,00
        04/10/2026;Huur;-300,00;1.150,00
        06/10/2026;Taxi;-20,00;630,00
        07/10/2026;Winkel;-125,00;478,00
        08/10/2026;Koffie;-10,00;468,00
        """
        let rows = try StatementImport.read(csv, currency: "EUR", columns: columns, calendar: cal)
        #expect(rows.map(\.verdict) == [.unverified, .verified, .signFlipped, .verified, .duplicate,
                                        .missingRowBefore, .digitsMisread, .verified])
        #expect(rows.filter(\.needsALook).map(\.id) == [3, 5, 6, 7])
    }

    @Test func newestFirstStatementsAreCheckedTheOtherWay() throws {
        let csv = """
        Date,Details,Amount,Balance
        03/10/2026,Shop,-20.00,80.00
        02/10/2026,Shop,-50.00,100.00
        01/10/2026,Pay,150.00,150.00
        """
        let rows = try StatementImport.read(csv, currency: "EUR", columns: columns, calendar: cal)
        #expect(rows.map(\.verdict) == [.unverified, .verified, .verified])
    }

    @Test func rowsWithoutTheirOwnBalanceAreCheckedTogether() throws {
        let csv = """
        Date,Details,Amount,Balance
        01/10/2026,Pay,100.00,100.00
        02/10/2026,Shop,-20.00,
        02/10/2026,Shop,-30.00,50.00
        03/10/2026,Cafe,-5.00,45.00
        """
        let rows = try StatementImport.read(csv, currency: "EUR", columns: columns, calendar: cal)
        #expect(rows.map(\.verdict) == [.unverified, .verified, .verified, .verified])
    }

    /// Ten rows, one date misread by a scan: that row is shown to the person, the rest read as usual
    @Test func oneBadDateIsFlaggedNotFatal() throws {
        var lines = ["Date,Details,Amount"]
        for d in 1...10 { lines.append(String(format: "%02d/10/2026,Shop %d,-%d.00", d, d, d)) }
        lines[4] = "3l/10/2026,Shop 4,-4.00"
        let rows = try StatementImport.read(lines.joined(separator: "\n"), currency: "EUR", calendar: cal)
        #expect(rows.count == 10)
        let bad = try #require(rows.first { $0.problem != nil })
        #expect(bad.id == 4 && bad.problem == .date("3l/10/2026"))
        // The row before's date, only as a suggestion
        #expect(bad.date == cal.date(bySettingHour: 12, minute: 0, second: 0, of: Fixture.date(2026, 10, 3)))
    }

    @Test func aThreeDigitYearIsNotADate() throws {
        var lines = ["Date,Details,Amount"]
        for d in 1...10 { lines.append(String(format: "%02d/10/2026,Shop,-%d.00", d, d)) }
        lines[2] = "02/10/202,Shop,-2.00"
        let rows = try StatementImport.read(lines.joined(separator: "\n"), currency: "EUR", calendar: cal)
        #expect(rows.first { $0.id == 2 }?.problem == .date("02/10/202"))
    }

    @Test func aDateFarFromTheRestIsAMisread() throws {
        var lines = ["Date,Details,Amount"]
        for d in 1...10 { lines.append(String(format: "%02d/10/2026,Shop,-%d.00", d, d)) }
        lines[6] = "06/10/2016,Shop,-6.00"
        let rows = try StatementImport.read(lines.joined(separator: "\n"), currency: "EUR", calendar: cal)
        #expect(rows.first { $0.id == 6 }?.problem == .date("06/10/2016"))
    }

    @Test func tooManyBadRowsStillFail() {
        let csv = "Date,Details,Amount\n01/10/2026,A,-1\n0x/10/2026,B,-2\n03/10/2026,C,-3\n0y/10/2026,D,-4\n05/10/2026,E,-5"
        #expect(throws: ImportError.unreadableDate(row: 2, text: "0x/10/2026")) {
            try StatementImport.read(csv, currency: "EUR", calendar: cal)
        }
    }

    @Test func anUnreadableAmountSuggestsTheBalancesMove() throws {
        var lines = ["Date,Details,Amount,Balance"]
        var balance = 1000
        for d in 1...10 {
            balance -= d
            lines.append(String(format: "%02d/10/2026,Shop,-%d.00,%d.00", d, d, balance))
        }
        lines[5] = "05/10/2026,Shop,-5.O0,985.00"
        let rows = try StatementImport.read(lines.joined(separator: "\n"), currency: "EUR", columns: columns, calendar: cal)
        let bad = try #require(rows.first { $0.id == 5 })
        #expect(bad.problem == .amount("-5.O0"))
        #expect(bad.amount == eur(-5))
        #expect(bad.needsALook)
    }

    @Test func digitsThatDifferInOneOrTwoPlaces() {
        #expect(StatementImport.differsInADigitOrTwo(12500, 15200))
        #expect(StatementImport.differsInADigitOrTwo(1000, 1001))
        #expect(!StatementImport.differsInADigitOrTwo(1000, 100))
        #expect(!StatementImport.differsInADigitOrTwo(12345, 54321))
        #expect(!StatementImport.differsInADigitOrTwo(500, 500))
    }
}

extension StatementVerdictTests {
    /// The person corrects a misread amount: the balance then proves it
    @Test func aFixedRowIsCheckedAgain() throws {
        let csv = """
        Date,Details,Amount,Balance
        01/10/2026,Pay,100.00,100.00
        02/10/2026,Shop,-25.00,48.00
        03/10/2026,Cafe,-5.00,43.00
        """
        var rows = try StatementImport.read(csv, currency: "EUR", columns: columns, calendar: cal)
        #expect(rows[1].verdict == .digitsMisread)
        rows[1].amount = eur(-52)
        rows = StatementImport.recheck(rows)
        #expect(rows.map(\.verdict) == [.unverified, .verified, .verified])
    }
}

extension StatementVerdictTests {
    /// Headings printed twice (Arabic, then English) and repeated on each page, some run together in
    /// one cell, and "carried forward" lines: none of them are payments, and none count as unreadable
    @Test func repeatedBilingualHeadingsAndCarriedForwardLinesAreNotPayments() throws {
        let heading = "التاريخ,التفاصيل,ملاحظات,سحب,إيداع,الرصيد"
        var lines = [heading, "Date,Details,Remarks,Debit,Credit,Balance", ",Opening balance,,,,100.00"]
        var balance = 100
        for page in 0..<4 {
            if page > 0 {
                lines += [heading.replacingOccurrences(of: "الرصيد", with: "الرصرد"),
                          "Date Details Remarks Debit Credit Balance,,,,,", ",Balance brought forward,,,,\(balance).00"]
            }
            for d in 1...3 {
                balance -= d
                lines.append(String(format: "%02d/10/2026,Shop %d,,%d.00,0.00,%d.00", page * 3 + d, d, d, balance))
            }
            lines.append("Balance carried forward \(balance).00,,,,,")
        }
        let rows = try StatementImport.read(lines.joined(separator: "\n"), currency: "SAR", calendar: cal)
        #expect(rows.count == 12)
        #expect(rows.allSatisfy { $0.problem == nil })
        #expect(rows.dropFirst().allSatisfy { $0.verdict == .verified })
    }
}
