//
//  StatementFormats.swift
//  NokaelCore
//
//  Statement files that aren't CSV or PDF, as banks around the world offer them:
//  Excel (.xlsx), OFX/QFX (US, Canada, much of Europe) and ISO 20022 camt.053
//  (European banks). Each becomes a plain table with "Date", "Description" and
//  "Amount" columns, and any balances the file states above it, so it goes
//  through the same reading and checks as a CSV. OFX and camt.053 label every
//  date and signed amount, so there's no layout to guess.
//

import Foundation
import Compression

extension StatementImport {

    /// A table from a statement file in one of these formats, with what kind it was; nil for anything else
    public static func otherFormat(_ data: Data) -> (kind: String, rows: [[String]])? {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return xlsxRows(data).map { ("xlsx", $0) }
        }
        guard let text = String(data: data.prefix(4096), encoding: .utf8) ?? String(data: data.prefix(4096), encoding: .isoLatin1)
        else { return nil }
        let whole = { String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? "" }
        if text.contains("OFXHEADER") || text.range(of: "<OFX>", options: .caseInsensitive) != nil {
            return ofxRows(whole()).map { ("ofx", $0) }
        }
        if text.contains("camt.053") || text.contains("BkToCstmrStmt") {
            return camtRows(whole()).map { ("camt", $0) }
        }
        return nil
    }

    // MARK: - OFX / QFX

    /// OFX 1 (SGML, tags often left open) and OFX 2 (XML) alike
    public static func ofxRows(_ text: String) -> [[String]]? {
        func value(_ tag: String, in block: String) -> String? {
            guard let r = block.range(of: "<\(tag)>([^<\\r\\n]*)", options: [.regularExpression, .caseInsensitive]) else { return nil }
            let v = block[r].drop(while: { $0 != ">" }).dropFirst().trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : xmlText(v)
        }
        let blocks = text.components(separatedBy: "<STMTTRN>").dropFirst()
            + text.components(separatedBy: "<stmttrn>").dropFirst()
        var rows: [[String]] = []
        for block in blocks {
            let body = block.components(separatedBy: "</STMTTRN>")[0]
            guard let posted = value("DTPOSTED", in: body) ?? value("DTUSER", in: body), posted.count >= 8,
                  let amount = value("TRNAMT", in: body) else { continue }
            let p = Array(posted)
            let day = "\(String(p[0..<4]))-\(String(p[4..<6]))-\(String(p[6..<8]))"
            let name = value("NAME", in: body) ?? value("PAYEE", in: body) ?? ""
            let memo = value("MEMO", in: body) ?? ""
            let words = name.isEmpty ? memo : memo.isEmpty || memo == name ? name : "\(name) \(memo)"
            rows.append([day, words, amount])
        }
        guard !rows.isEmpty else { return nil }
        var above: [[String]] = []
        if let currency = value("CURDEF", in: text) { above.append(["Currency", currency]) }
        if let ledger = text.range(of: "<LEDGERBAL>", options: .caseInsensitive),
           let closing = value("BALAMT", in: String(text[ledger.upperBound...])) {
            above.append(["Closing balance: \(closing)"])
        }
        return above + [["Date", "Description", "Amount"]] + rows
    }

    // MARK: - camt.053

    public static func camtRows(_ text: String) -> [[String]]? {
        // "<ns2:Ntry>" and "<Ntry>" alike
        let xml = text.replacingOccurrences(of: #"<(/?)[A-Za-z0-9_]+:"#, with: "<$1", options: .regularExpression)
        func first(_ pattern: String, in s: String) -> String? {
            guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
            // What's between the opening tag and the closing one
            let m = String(s[r])
            guard let gt = m.firstIndex(of: ">"), let close = m.range(of: "</", options: .backwards), gt < close.lowerBound
            else { return nil }
            return xmlText(String(m[m.index(after: gt)..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        func signed(_ s: String) -> String? {
            guard let amount = first(#"<Amt\b[^>]*>[^<]*</Amt>"#, in: s) else { return nil }
            return first(#"<CdtDbtInd>[^<]*</CdtDbtInd>"#, in: s) == "DBIT" ? "-" + amount : amount
        }
        var rows: [[String]] = []
        for entry in xml.components(separatedBy: "<Ntry>").dropFirst() {
            let e = entry.components(separatedBy: "</Ntry>")[0]
            let dated = e.range(of: #"<BookgDt>[\s\S]*?</BookgDt>"#, options: .regularExpression).map { String(e[$0]) }
                ?? e.range(of: #"<ValDt>[\s\S]*?</ValDt>"#, options: .regularExpression).map { String(e[$0]) } ?? ""
            guard let when = first(#"<Dt>[^<]*</Dt>"#, in: dated) ?? first(#"<DtTm>[^<]*</DtTm>"#, in: dated),
                  when.count >= 10, let amount = signed(e) else { continue }
            var words: [String] = []
            var rest = e[...]
            while let r = rest.range(of: #"<Ustrd>[^<]*</Ustrd>"#, options: .regularExpression) {
                if let w = first(#"<Ustrd>[^<]*</Ustrd>"#, in: String(rest[r])) { words.append(w) }
                rest = rest[r.upperBound...]
            }
            let name = first(#"<Nm>[^<]*</Nm>"#, in: e)
            let details = words.isEmpty ? (first(#"<AddtlNtryInf>[^<]*</AddtlNtryInf>"#, in: e) ?? name ?? "") : words.joined(separator: " ")
            let line = name.map { details.contains($0) ? details : "\($0) \(details)" } ?? details
            rows.append([String(when.prefix(10)), line.trimmingCharacters(in: .whitespaces), amount])
        }
        guard !rows.isEmpty else { return nil }
        var above: [[String]] = []
        if let ccy = xml.range(of: #"<Amt\b[^>]*Ccy="([A-Z]{3})""#, options: .regularExpression) {
            above.append(["Currency", String(xml[ccy].suffix(4).prefix(3))])
        }
        for bal in xml.components(separatedBy: "<Bal>").dropFirst() {
            let b = bal.components(separatedBy: "</Bal>")[0]
            guard let code = first(#"<Cd>[^<]*</Cd>"#, in: b), let amount = signed(b) else { continue }
            if code == "OPBD" || code == "PRCD" { above.append(["Opening balance: \(amount)"]) }
            if code == "CLBD" { above.append(["Closing balance: \(amount)"]) }
        }
        return above + [["Date", "Description", "Amount"]] + rows
    }

    /// "&amp;" → "&", and the other XML escapes
    static func xmlText(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (code, ch) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: code, with: ch)
        }
        return out
    }

    // MARK: - Excel

    /// The first sheet of an .xlsx workbook, with dates written as yyyy-MM-dd. Old .xls files aren't read.
    public static func xlsxRows(_ data: Data) -> [[String]]? {
        guard let zip = ZipFile(data) else { return nil }
        func xml(_ path: String) -> String? { zip.file(path).flatMap { String(data: $0, encoding: .utf8) } }

        // Shared strings: <si> holds one or more <t> runs
        var shared: [String] = []
        if let strings = xml("xl/sharedStrings.xml") {
            for si in strings.components(separatedBy: "<si>").dropFirst() {
                let item = si.components(separatedBy: "</si>")[0]
                shared.append(texts(in: item))
            }
        }
        // Which cell styles show a date
        var dateStyles = Set<Int>()
        if let styles = xml("xl/styles.xml") {
            var custom: [Int: String] = [:]
            for m in matches(#"<numFmt\b[^>]*/>"#, in: styles) {
                if let id = attribute("numFmtId", in: m).flatMap(Int.init), let code = attribute("formatCode", in: m) {
                    custom[id] = xmlText(code)
                }
            }
            if let xfs = styles.range(of: #"<cellXfs[\s\S]*?</cellXfs>"#, options: .regularExpression) {
                for (i, xf) in matches(#"<xf\b[^>]*>"#, in: String(styles[xfs])).enumerated() {
                    let id = attribute("numFmtId", in: xf).flatMap(Int.init) ?? 0
                    if (14...22).contains(id) || (45...47).contains(id) || custom[id].map(isDateFormat) == true { dateStyles.insert(i) }
                }
            }
        }
        guard let sheet = xml(firstSheetPath(zip) ?? "xl/worksheets/sheet1.xml") else { return nil }

        var rows: [[String]] = []
        for rowXML in sheet.components(separatedBy: "<row").dropFirst() {
            let row = rowXML.components(separatedBy: "</row>")[0]
            var cells: [String] = []
            for cell in matches(#"<c\b[^>]*?(?:/>|>[\s\S]*?</c>)"#, in: row) {
                let head = String(cell.prefix { $0 != ">" })
                guard let ref = attribute("r", in: head) else { continue }
                let column = ref.prefix { $0.isLetter }.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
                let type = attribute("t", in: head)
                let raw = cell.range(of: #"<v>[^<]*</v>"#, options: .regularExpression)
                    .map { String(cell[$0].dropFirst(3).dropLast(4)) }
                var value: String
                switch type {
                case "s": value = raw.flatMap(Int.init).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
                case "inlineStr": value = texts(in: cell)
                case "str", "e": value = xmlText(raw ?? "")
                case "b": value = raw == "1" ? "TRUE" : "FALSE"
                default:
                    value = raw ?? ""
                    if let style = attribute("s", in: head).flatMap(Int.init), dateStyles.contains(style), let serial = Double(value) {
                        value = excelDay(serial)
                    } else if let d = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) {
                        value = "\(d)"
                    }
                }
                guard column >= 0, column < 200 else { continue }
                if cells.count <= column { cells += Array(repeating: "", count: column + 1 - cells.count) }
                cells[column] = value
            }
            rows.append(cells)
        }
        return rows.contains { !$0.allSatisfy(\.isEmpty) } ? rows : nil
    }

    /// The workbook's first sheet, by the order the workbook lists them
    private static func firstSheetPath(_ zip: ZipFile) -> String? {
        guard let book = zip.file("xl/workbook.xml").flatMap({ String(data: $0, encoding: .utf8) }),
              let rels = zip.file("xl/_rels/workbook.xml.rels").flatMap({ String(data: $0, encoding: .utf8) }),
              let sheet = matches(#"<sheet\b[^>]*>"#, in: book).first,
              let id = attribute("r:id", in: sheet),
              let rel = matches(#"<Relationship\b[^>]*>"#, in: rels).first(where: { attribute("Id", in: $0) == id }),
              let target = attribute("Target", in: rel) else { return nil }
        return target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
    }

    /// A number format that shows a day: has a day or year in it, outside quoted text and [colours]
    static func isDateFormat(_ code: String) -> Bool {
        let plain = code.replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]"#, with: "", options: .regularExpression).lowercased()
        return plain.contains("d") || plain.contains("y")
    }

    /// Excel counts days from 30 December 1899
    static func excelDay(_ serial: Double) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let start = utc.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        let day = utc.date(byAdding: .day, value: Int(serial.rounded(.down)), to: start)!
        let c = utc.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let r = tag.range(of: "\\b\(NSRegularExpression.escapedPattern(for: name))=\"[^\"]*\"", options: .regularExpression) else { return nil }
        return String(tag[r].drop { $0 != "\"" }.dropFirst().dropLast())
    }

    private static func texts(in xml: String) -> String {
        matches(#"<t\b[^>]*>[^<]*</t>"#, in: xml).map { t in xmlText(String(t.drop { $0 != ">" }.dropFirst().prefix { $0 != "<" })) }.joined()
    }
}

/// Just enough of the zip format to read an .xlsx: stored and deflated files, no zip64
struct ZipFile {
    private let data: Data
    private var entries: [String: (method: UInt16, size: Int, compressed: Int, offset: Int)] = [:]

    init?(_ data: Data) {
        self.data = Data(data)
        let bytes = [UInt8](self.data)
        func u16(_ i: Int) -> Int { i + 1 < bytes.count ? Int(bytes[i]) | Int(bytes[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // The end of the central directory is in the last 64 KB
        guard bytes.count > 22 else { return nil }
        var end = -1
        for i in stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1) where u32(i) == 0x06054B50 {
            end = i; break
        }
        guard end >= 0 else { return nil }
        var p = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard u32(p) == 0x02014B50, p + 46 <= bytes.count else { return nil }
            let nameLength = u16(p + 28)
            guard p + 46 + nameLength <= bytes.count else { return nil }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            entries[name] = (UInt16(u16(p + 10)), u32(p + 24), u32(p + 20), u32(p + 42))
            p += 46 + nameLength + u16(p + 30) + u16(p + 32)
        }
    }

    func file(_ name: String) -> Data? {
        guard let e = entries[name], e.size < 50_000_000 else { return nil }
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        guard e.offset + 30 <= bytes.count else { return nil }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard start + e.compressed <= bytes.count else { return nil }
        let packed = Array(bytes[start..<(start + e.compressed)])
        switch e.method {
        case 0: return Data(packed)
        case 8:
            guard e.size > 0 else { return Data() }
            var out = [UInt8](repeating: 0, count: e.size)
            let n = compression_decode_buffer(&out, e.size, packed, packed.count, nil, COMPRESSION_ZLIB)
            return n == e.size ? Data(out) : nil
        default: return nil
        }
    }
}
