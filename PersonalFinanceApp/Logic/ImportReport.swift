//
//  ImportReport.swift
//  Nokael Money
//
//  A problem report for a statement the app couldn't read, that the person can
//  choose to send us. It describes how the file is laid out and where reading
//  stopped, never what's in it: no names, account numbers, amounts, payment
//  details or file name. Every cell is reduced to its shape ("01JUL26" becomes
//  "99AAA99", "1,234.50Cr" becomes "9,9.9Aa", any words become "words×3").
//  The person sees the whole report before anything is sent.
//

import Foundation
import UIKit
import NokaelCore

enum ImportReport {
    static let address = "money@nokael.com"
    static let subject = "Statement problem report"

    /// The whole report, as the person sees it and as it's sent
    @MainActor
    static func make(_ review: StatementReview, bank: String) -> String {
        var lines = ["Nokael Money statement report"]
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        lines.append("App \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(model())")
        lines.append("Region \(Locale.current.identifier) · App currency \(review.appCurrency)"
                     + " · Account type \(review.account.map { "\($0.kind)" } ?? "?")")
        let bankName = bank.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bankName.isEmpty { lines.append("Bank (typed by you): \(String(bankName.prefix(40)))") }
        lines.append("")
        lines += body(review)
        return lines.joined(separator: "\n")
    }

    /// Everything about the file and the reading: separate from the device lines, so tests can check it
    @MainActor
    static func body(_ review: StatementReview) -> [String] {
        var lines: [String] = []
        let kind = review.fileKind.isEmpty ? "unknown" : review.fileKind.uppercased()
        var file = "File: \(kind), \(sizeText(review.fileBytes))"
        if let trace = review.pdfTrace, trace.pages > 0 { file += ", \(trace.pages) \(trace.pages == 1 ? "page" : "pages")" }
        lines.append(file)
        if let theirs = review.fileCurrency { lines.append("Currency in the file: \(theirs)") }

        // Where it stopped
        if let failure = review.failure {
            lines.append("Problem: \(failure)" + (review.failedRow.map { " at row \($0)" } ?? ""))
        } else if review.needsColumns {
            lines.append("Problem: the app asked which column is which")
        } else if let check = review.balanceCheck, !check.allAddUp {
            lines.append("Problem: \(check.rows - check.addUp) of \(check.rows) rows don't follow the balance")
        } else if review.currencyProblem != nil {
            lines.append("Problem: the file's currency isn't the account's")
        } else {
            lines.append("Problem: none found by the app (sent by the person)")
        }
        if let question = review.layout?.question {
            switch question {
            case .outOrIn: lines.append("Question asked: which money column is money out")
            case .whichAmount: lines.append("Question asked: which column is the amount")
            }
        }

        // How a PDF was read
        if let t = review.pdfTrace {
            var read = "Read as: \(t.method.isEmpty ? "nothing" : t.method)"
            if let share = t.textShare { read += " · text reader \(t.textRows) rows, \(percent(share)) follow the balance" }
            if let share = t.drawnShare { read += " · drawing reader \(t.drawnRows) rows, \(percent(share)) follow the balance" }
            if let share = t.scannedShare { read += " · picture reader \(t.scannedRows) rows, \(percent(share)) follow the balance" }
            if t.scannedShare != nil || t.method == "scanned" { read += " · \(t.scannedTables) tables seen in the picture" }
            lines.append(read)
            if !t.columns.isEmpty {
                lines.append("Column names on the page: " + t.columns.map { "\(columnName($0.name)) [\($0.minX)–\($0.maxX)]" }
                    .joined(separator: " · "))
                lines.append("Rows found on the first page with a table: \(t.datesFound)")
            }
        }

        // The table as the app saw it, as shapes
        if let layout = review.layout {
            lines.append("Columns: " + layout.names.map(columnName).joined(separator: " · "))
            if let c = review.columnsInUse {
                let used = [("date", c.date), ("details", c.description), ("amount", c.amount), ("out", c.debit),
                            ("in", c.credit), ("balance", c.balance)]
                    .compactMap { name, i in i.map { "\(name) \($0 + 1)" } }
                lines.append("Columns used: " + (used.isEmpty ? "none" : used.joined(separator: ", ")))
            }
        }
        lines.append("Rows read: \(review.rows.count)" + (review.balanceCheck.map { " · \($0.addUp) of \($0.rows) follow the balance" } ?? ""))
        lines += verdictLines(review.rows)
        if review.flipSigns { lines.append("Purchases shown as positive: on") }
        if let text = review.seenText {
            let table = StatementImport.csvRows(text)
            let header = review.layout?.headerIndex ?? 0
            let body = Array(table.dropFirst(header + 1))
            var wanted = Array(body.indices.prefix(4))
            if let row = review.failedRow, body.indices.contains(row - 1), !wanted.contains(row - 1) { wanted.append(row - 1) }
            // The first rows the app couldn't read, as shapes, so the pattern it missed can be seen
            for row in review.rows.filter({ $0.problem != nil }).map(\.id).sorted().prefix(2)
            where body.indices.contains(row - 1) && !wanted.contains(row - 1) { wanted.append(row - 1) }
            if !wanted.isEmpty {
                lines.append("First rows, as shapes (· is empty):")
                for i in wanted { lines.append("  \(i + 1): " + body[i].map(shape).joined(separator: " | ")) }
            }
            lines.append("Rows in the table: \(body.count)")
        }
        return lines
    }

    /// Which rows the running balance doubts and why, and which cells couldn't be read: row numbers and kinds only
    static func verdictLines(_ rows: [StatementRow]) -> [String] {
        func list(_ ids: [Int]) -> String {
            let sorted = ids.sorted()
            return sorted.prefix(12).map(String.init).joined(separator: ", ") + (sorted.count > 12 ? " +\(sorted.count - 12)" : "")
        }
        var out: [String] = []
        let doubts: [(RowVerdict, String)] = [(.signFlipped, "sign the other way"), (.duplicate, "same as the row before"),
                                              (.digitsMisread, "a digit or two off"), (.missingRowBefore, "a row missing before")]
        let found = doubts.compactMap { kind, name -> String? in
            let ids = rows.filter { $0.verdict == kind }.map(\.id)
            return ids.isEmpty ? nil : "\(name): rows \(list(ids))"
        }
        if !found.isEmpty { out.append("Balance doubts: " + found.joined(separator: " · ")) }
        let dates = rows.filter { if case .date = $0.problem { true } else { false } }.map(\.id)
        let amounts = rows.filter { if case .amount = $0.problem { true } else { false } }.map(\.id)
        if !dates.isEmpty || !amounts.isEmpty {
            out.append("Unreadable: " + [dates.isEmpty ? nil : "dates in rows \(list(dates))",
                                         amounts.isEmpty ? nil : "amounts in rows \(list(amounts))"].compactMap { $0 }.joined(separator: " · "))
        }
        return out
    }

    /// A column's name only when it's one banks use; anything else could be about the person
    static func columnName(_ name: String) -> String {
        let plain = name.lowercased().trimmingCharacters(in: .whitespaces)
        if plain.isEmpty { return "(none)" }
        let known = StatementImport.knownColumnNames
        if known.contains(plain) { return name }
        let words = plain.split(separator: " ").map(String.init)
        // Two languages on one name ("التفاصيل Details"): keep the words the app knows
        let kept = words.filter { known.contains($0) }
        let unknown = words.count - kept.count
        if kept.isEmpty { return "unknown (\(words.count) \(words.count == 1 ? "word" : "words"))" }
        return kept.joined(separator: " ") + (unknown > 0 ? " +\(unknown) unknown" : "")
    }

    /// What a cell looks like, without what it says
    static func shape(_ cell: String) -> String {
        let text = cell.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "·" }
        // A date: its exact pattern helps, and on its own it isn't about the person
        if let r = text.range(of: StatementPDF.leadingDate, options: .regularExpression) {
            let rest = text[r.upperBound...].split(separator: " ").count
            return pattern(String(text[r]), keepLengths: true) + (rest > 0 ? " +words×\(rest)" : "")
        }
        // An amount: its signs and separators, never how big it is
        if StatementImport.amount(text, currency: "USD") != nil { return pattern(text, keepLengths: false) }
        let words = text.split(separator: " ").count
        return "words×\(words)"
    }

    /// Digits become 9, capitals A, small letters a; other marks stay. Without lengths, each run counts once.
    private static func pattern(_ text: String, keepLengths: Bool) -> String {
        var out = ""
        for ch in text {
            let c: Character = ch.isNumber ? "9" : ch.isUppercase ? "A" : ch.isLetter ? "a" : ch
            if !keepLengths, let last = out.last, last == c, c == "9" || c == "A" || c == "a" { continue }
            out.append(c)
        }
        return out
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private static func sizeText(_ bytes: Int) -> String {
        bytes < 1024 ? "under 1 KB" : bytes < 1_048_576 ? "\(bytes / 1024) KB" : "\(bytes / 1_048_576) MB"
    }

    private static func model() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// The email, ready to open in Mail
    static func mailURL(_ report: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = address
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: report)]
        return c.url
    }
}
