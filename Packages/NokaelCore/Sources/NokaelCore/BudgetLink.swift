//
//  BudgetLink.swift
//  NokaelCore
//
//  A budget shared with someone: each category's plan for a month, in a link. Whoever receives it can
//  look at it and save it to their own budget, or ignore it. Like OweLink there's no server: everything
//  is after the "#", which a browser never sends to the website.
//

import Foundation

public struct BudgetLink: Hashable, Sendable {
    public struct Line: Hashable, Sendable, Codable {
        public var name: String
        public var amount: Decimal
        public init(name: String, amount: Decimal) {
            self.name = name
            self.amount = amount
        }
    }

    /// Who shared it, from their profile; may be empty
    public var from: String
    public var currency: String
    /// A BudgetMonth key, "2026-12"
    public var month: String
    public var lines: [Line]

    public init(from: String, currency: String, month: String, lines: [Line]) {
        self.from = from
        self.currency = currency
        self.month = month
        self.lines = lines
    }

    public static let path = "/budget"
    static let mostLines = 60
    static let longestName = 40

    public var total: Decimal { lines.reduce(0) { $0 + $1.amount } }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = OweLink.host
        parts.path = Self.path
        parts.percentEncodedFragment = fragment
        return parts.url!
    }

    public var appURL: URL {
        var parts = URLComponents()
        parts.scheme = WidgetLink.scheme
        parts.host = "budget"
        parts.percentEncodedFragment = fragment
        return parts.url!
    }

    private var fragment: String {
        var list = ["v=1", "c=\(Self.encode(currency))", "m=\(Self.encode(month))"]
        if !from.isEmpty { list.append("n=\(Self.encode(from))") }
        for line in lines.prefix(Self.mostLines) {
            list.append("b=\(Self.encode(String(line.name.prefix(Self.longestName))))*\(Self.plain(line.amount))")
        }
        return list.joined(separator: "&")
    }

    public init?(url: URL) {
        let isWeb = url.scheme == "https" && url.host()?.lowercased() == OweLink.host && url.path().hasPrefix(Self.path)
        let isApp = url.scheme == WidgetLink.scheme && url.host() == "budget"
        guard isWeb || isApp,
              let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment else { return nil }
        var values: [String: String] = [:]
        var lines: [Line] = []
        let posix = Locale(identifier: "en_US_POSIX")
        for pair in fragment.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            if kv[0] == "b" {
                let parts = kv[1].split(separator: "*", maxSplits: 1).map(String.init)
                guard parts.count == 2, lines.count < Self.mostLines,
                      let name = parts[0].removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines).filter({ !$0.isNewline }),
                      !name.isEmpty,
                      let amount = Decimal(string: parts[1], locale: posix), amount >= 0, amount < 1_000_000_000 else { continue }
                lines.append(Line(name: String(name.prefix(Self.longestName)), amount: amount))
            } else if let value = kv[1].removingPercentEncoding {
                values[kv[0]] = value
            }
        }
        guard values["v"] == "1", let currency = values["c"]?.uppercased(), currency.count == 3, currency.allSatisfy(\.isLetter),
              let month = values["m"], Self.isMonth(month), !lines.isEmpty else { return nil }
        self.currency = currency
        self.month = month
        self.lines = lines
        from = String((values["n"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }.prefix(OweLink.longestName))
    }

    static func isMonth(_ text: String) -> Bool {
        let parts = text.split(separator: "-")
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]) else { return false }
        return (2000...2200).contains(year) && (1...12).contains(month)
    }

    // MARK: - Matching it to your own categories

    /// Each shared line against your categories by name: one you have (with what you plan now), or a new one
    public struct Match: Hashable, Sendable {
        public var line: Line
        /// Your category with the same name, ignoring case and spaces at the ends
        public var categoryId: UUID?
        public var plannedNow: Decimal
        public var isNew: Bool { categoryId == nil }
    }

    public func matches(to categories: [(id: UUID, name: String, planned: Decimal)]) -> [Match] {
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        // The same name twice in a link: the later one wins, once
        var seen = Set<String>()
        var result: [Match] = []
        for line in lines.reversed() where seen.insert(key(line.name)).inserted {
            let mine = categories.first { key($0.name) == key(line.name) }
            result.append(Match(line: line, categoryId: mine?.id, plannedNow: mine?.planned ?? 0))
        }
        return result.reversed()
    }

    // MARK: - Writing it

    private static let allowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._")
        return set
    }()

    private static func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }

    private static func plain(_ value: Decimal) -> String {
        var copy = value
        return NSDecimalString(&copy, Locale(identifier: "en_US_POSIX"))
    }
}
