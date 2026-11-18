//
//  Recap.swift
//  NokaelCore
//
//  What a month's share card says: the best true thing about the month, in
//  percentages only. A recap never carries an amount or a currency, so people
//  can post it without showing what they earn or spend.
//

import Foundation

public struct MonthRecap: Hashable, Sendable {
    public enum Headline: Hashable, Sendable {
        /// Kept this percent of what came in
        case kept(percent: Int)
        /// Spent this percent less than the month before
        case spentLess(percent: Int)
        /// Stayed within the plan in this many of the planned categories
        case onBudget(categories: Int, of: Int)
        /// Nothing to celebrate in numbers: just where it went
        case atAGlance
    }

    public struct Share: Hashable, Sendable {
        public let name: String
        /// Share of the month's spending, 1…100
        public let percent: Int

        public init(name: String, percent: Int) {
            self.name = name
            self.percent = percent
        }
    }

    public let month: String
    public let headline: Headline
    /// Up to three largest spending categories, as shares of spending
    public let shares: [Share]

    public init(month: String, headline: Headline, shares: [Share]) {
        self.month = month
        self.headline = headline
        self.shares = shares
    }

    /// Worth offering to share: something was spent this month
    public static func from(_ report: MonthReport) -> MonthRecap? {
        let totals = report.totals
        guard totals.spending.isPositive else { return nil }
        return MonthRecap(month: totals.month, headline: headline(report), shares: shares(report))
    }

    static func headline(_ report: MonthReport) -> Headline {
        let totals = report.totals
        if let rate = totals.savingsRate {
            let kept = Int((rate * 100).rounded())
            if kept >= 1 { return .kept(percent: min(kept, 100)) }
        }
        let before = report.previous.spending
        if before.isPositive, totals.spending.minorUnits < before.minorUnits {
            let less = Int((Double(before.minorUnits - totals.spending.minorUnits) / Double(before.minorUnits) * 100).rounded())
            if less >= 5 { return .spentLess(percent: less) }
        }
        let planned = report.spending.filter { $0.planned != nil }
        if planned.count >= 2 {
            let within = planned.filter { $0.amount.minorUnits <= ($0.planned?.minorUnits ?? 0) }.count
            if within * 2 >= planned.count { return .onBudget(categories: within, of: planned.count) }
        }
        return .atAGlance
    }

    static func shares(_ report: MonthReport) -> [Share] {
        let total = report.totals.spending.minorUnits
        guard total > 0 else { return [] }
        return report.spending
            .filter { $0.amount.isPositive }
            .prefix(3)
            .map { Share(name: $0.name, percent: max(1, Int((Double($0.amount.minorUnits) / Double(total) * 100).rounded()))) }
    }
}
