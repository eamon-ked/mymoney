//
//  OweLink.swift
//  NokaelCore
//
//  The link in a "you owe me" reminder. Whoever receives it taps it, and their own Nokael Money offers to
//  add what they owe. There is no server: everything is in the link itself, after the "#", which a browser
//  never sends to the website. Nothing is added until the person who owes says it's right.
//

import Foundation

public struct OweLink: Hashable, Sendable {
    /// The whole amount owed, not a change: tapping a newer reminder brings the total up to date
    public var amount: Decimal
    public var currency: String
    /// Who is owed: the sender's name from their profile, if they set one
    public var name: String
    public var payBackBy: Date?

    public init(amount: Decimal, currency: String, name: String, payBackBy: Date? = nil) {
        self.amount = amount
        self.currency = currency
        self.name = name
        self.payBackBy = payBackBy
    }

    public static let host = "money.nokael.com"
    public static let path = "/owe"
    /// The longest name kept from a link
    static let longestName = 60

    /// The web link to send. It opens the app when it's installed, and a page with the App Store link when not.
    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = Self.host
        parts.path = Self.path
        parts.percentEncodedFragment = Self.encode(fields)
        return parts.url!
    }

    /// The same, straight into the app; the web page's button uses it
    public var appURL: URL {
        var parts = URLComponents()
        parts.scheme = WidgetLink.scheme
        parts.host = "owe"
        parts.percentEncodedFragment = Self.encode(fields)
        return parts.url!
    }

    private var fields: [(String, String)] {
        var list = [("v", "1"), ("a", Self.plain(amount)), ("c", currency)]
        if !name.isEmpty { list.append(("n", name)) }
        if let payBackBy { list.append(("d", Self.day.string(from: payBackBy))) }
        return list
    }

    /// Reads either kind of link; nil for anything else or anything that doesn't add up
    public init?(url: URL) {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let isWeb = url.scheme == "https" && url.host()?.lowercased() == Self.host && url.path().hasPrefix(Self.path)
        let isApp = url.scheme == WidgetLink.scheme && url.host() == "owe"
        guard isWeb || isApp, let fragment = parts?.percentEncodedFragment else { return nil }
        var values: [String: String] = [:]
        for pair in fragment.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, let value = kv[1].removingPercentEncoding else { continue }
            values[kv[0]] = value
        }
        guard values["v"] == "1",
              let text = values["a"], let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0, amount < 1_000_000_000,
              let currency = values["c"]?.uppercased(), currency.count == 3, currency.allSatisfy(\.isLetter) else { return nil }
        self.amount = amount
        self.currency = currency
        let name = (values["n"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }
        self.name = String(name.prefix(Self.longestName))
        payBackBy = values["d"].flatMap { Self.day.date(from: $0) }
    }

    // MARK: - What adding it would do

    /// What the person who owes already has for this person, compared with the link
    public enum Change: Equatable, Sendable {
        /// Nothing recorded yet, or less than the link says: what's owed goes up by this much
        case add(Decimal)
        /// More recorded than the link says: what's owed comes down by this much
        case lower(Decimal)
        /// Already the same
        case same
    }

    /// `owedNow` is what the person already owes them in the app (0 when nothing, never negative)
    public static func change(owedNow: Decimal, linkSays: Decimal) -> Change {
        let now = max(owedNow, 0)
        if linkSays > now { return .add(linkSays - now) }
        if linkSays < now { return .lower(now - linkSays) }
        return .same
    }

    // MARK: - Writing it

    private static let allowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    private static func encode(_ fields: [(String, String)]) -> String {
        fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
    }

    private static func plain(_ value: Decimal) -> String {
        var copy = value
        return NSDecimalString(&copy, Locale(identifier: "en_US_POSIX"))
    }

    /// A calendar day, written and read on each phone's own clock, so 1 December stays 1 December
    private static var day: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
}
