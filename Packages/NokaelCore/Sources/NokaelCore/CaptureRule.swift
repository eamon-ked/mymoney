//
//  CaptureRule.swift
//  NokaelCore
//
//  What a person said a bank message really was, remembered for the next one like it. When someone turns
//  "LoanRecovery-EMI" from money in into a payment to their loan, next month's message is saved that way
//  too, still marked to check. Rules come only from the person's own changes, never from a guess.
//

import Foundation

public struct CaptureRule: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Money in that was money out, or the other way round
        case flip
        /// A payment to a loan or card: `otherId` is the loan or card
        case debtPayment
        /// A move between your own accounts: `otherId` is the other account
        case transfer
        /// Money lent to, or back from, a person: `otherId` is the person
        case lending
        /// Paying a person back: `otherId` is the person
        case payBack
    }

    /// The bank message's name for it, made plain by `key(_:)`
    public var key: String
    /// Whether the message read as money in when it arrived
    public var arrivedAsIncome: Bool
    /// The account the message was about
    public var accountId: UUID
    public var kind: Kind
    public var otherId: UUID?
    public var learnedAt: Date

    public init(key: String, arrivedAsIncome: Bool, accountId: UUID, kind: Kind, otherId: UUID?, learnedAt: Date = Date()) {
        self.key = key
        self.arrivedAsIncome = arrivedAsIncome
        self.accountId = accountId
        self.kind = kind
        self.otherId = otherId
        self.learnedAt = learnedAt
    }

    /// Kept at most; the oldest is dropped first
    public static let most = 50

    /// "LoanRecovery-EMI", "LOANRECOVERY EMI 0425" and "loanrecovery-emi" are the same: letters only, any
    /// language, no case or accents. Too short to tell apart (under 4 letters) gives nil, so no rule is made.
    public static func key(_ memo: String) -> String? {
        let letters = memo.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let key = String(String.UnicodeScalarView(letters))
        return key.count >= 4 ? key : nil
    }

    /// The rule for this message, if the person made one
    public static func match(memo: String, income: Bool, accountId: UUID, in rules: [CaptureRule]) -> CaptureRule? {
        guard let key = key(memo) else { return nil }
        return rules.last { $0.key == key && $0.arrivedAsIncome == income && $0.accountId == accountId }
    }

    /// The list with this rule in place of any for the same message and account
    public static func learning(_ rule: CaptureRule, in rules: [CaptureRule]) -> [CaptureRule] {
        var list = rules.filter { !($0.key == rule.key && $0.arrivedAsIncome == rule.arrivedAsIncome && $0.accountId == rule.accountId) }
        list.append(rule)
        if list.count > most { list.removeFirst(list.count - most) }
        return list
    }

    /// The list without any rule for this message and account
    public static func forgetting(key: String, income: Bool, accountId: UUID, in rules: [CaptureRule]) -> [CaptureRule] {
        rules.filter { !($0.key == key && $0.arrivedAsIncome == income && $0.accountId == accountId) }
    }
}
