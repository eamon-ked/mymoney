//
//  SafePeriod.swift
//  Nokael Money
//
//  How far ahead safe to spend looks. The person picks it on the breakdown,
//  and Home, the breakdown and the widget all use it. It's this phone's choice,
//  so it's kept in UserDefaults rather than in the data a backup carries.
//

import Foundation
import NokaelCore

enum SafePeriod: String, CaseIterable {
    case untilPayday, week, monthEnd, date

    var title: String {
        switch self {
        case .untilPayday: "Until payday"
        case .week: "7 days"
        case .monthEnd: "Month end"
        case .date: "A date"
        }
    }

    private static let key = "safePeriod"
    /// Demo data (tests and screenshots) keeps its own choice, so it never changes the person's
    private static var defaults: UserDefaults {
        CommandLine.arguments.contains("-demoData") ? UserDefaults(suiteName: "demoData") ?? .standard : .standard
    }
    private static let dateKey = "safePeriodDate"

    static var saved: SafePeriod {
        get {
            let period = defaults.string(forKey: key).flatMap(SafePeriod.init) ?? .untilPayday
            // A picked date that isn't still ahead goes back to payday: a period ending today counts none
            // of the bills due soon, and the choice shown should match the figure
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
            if period == .date, savedDate < tomorrow { return .untilPayday }
            return period
        }
        set { defaults.set(newValue.rawValue, forKey: key) }
    }

    static var savedDate: Date {
        get { defaults.object(forKey: dateKey) as? Date ?? Date() }
        set { defaults.set(newValue, forKey: dateKey) }
    }

    /// The last moment counted; nil means the usual end (the day before payday, or the month's end)
    @MainActor func end(in s: FinanceSnapshot, picked: Date = SafePeriod.savedDate) -> Date? {
        switch self {
        case .untilPayday: return nil
        case .week: return s.endOfDay(s.calendar.date(byAdding: .day, value: 7, to: s.today) ?? s.today)
        case .monthEnd:
            let start = BudgetMonth.start(of: s.monthKey, calendar: s.calendar) ?? s.today
            return s.endOfDay(s.calendar.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? s.today)
        case .date:
            // A date that has passed falls back to payday rather than showing a period that's over
            return picked > s.endOfDay(s.today) ? s.endOfDay(picked) : nil
        }
    }

    /// Where "A date" starts: the usual end (the day before payday), or a week ahead when that's today
    @MainActor static func defaultDate(in s: FinanceSnapshot) -> Date {
        let usual = s.safeToSpend(through: nil).periodEnd
        let week = s.calendar.date(byAdding: .day, value: 7, to: s.today) ?? s.today
        return usual > s.endOfDay(s.today) ? usual : week
    }

    /// The saved choice, worked out on this snapshot
    @MainActor static func safeToSpend(_ s: FinanceSnapshot) -> SafeToSpend {
        s.safeToSpend(through: saved.end(in: s))
    }
}
