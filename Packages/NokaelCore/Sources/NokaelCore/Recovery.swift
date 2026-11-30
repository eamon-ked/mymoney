//
//  Recovery.swift
//  NokaelCore
//
//  Helping someone put their money right after things were deleted: which deleted
//  payments explain a difference with the bank, and which automatic copies to keep.
//

import Foundation

public enum GapFinder {
    /// The fewest deleted payments whose amounts, added back, make up `gap` exactly
    /// (all in minor units, signed as their effect on the account). Only the `limit`
    /// first candidates are tried, at most `maxItems` together, so it stays quick.
    public static func explain(gap: Int64, candidates: [(id: UUID, minor: Int64)],
                               maxItems: Int = 4, limit: Int = 20) -> [UUID]? {
        guard gap != 0 else { return nil }
        let pool = Array(candidates.filter { $0.minor != 0 }.prefix(limit))
        for size in 1...max(1, min(maxItems, pool.count)) where size <= pool.count {
            if let found = search(pool, from: 0, size: size, left: gap) { return found }
        }
        return nil
    }

    private static func search(_ pool: [(id: UUID, minor: Int64)], from: Int, size: Int, left: Int64) -> [UUID]? {
        if size == 0 { return left == 0 ? [] : nil }
        guard from < pool.count else { return nil }
        for i in from..<pool.count {
            if let rest = search(pool, from: i + 1, size: size - 1, left: left - pool[i].minor) {
                return [pool[i].id] + rest
            }
        }
        return nil
    }
}

public enum BackupKeep {
    /// Which automatic copies to keep: the `daily` newest, then the newest of each
    /// earlier week, for `weekly` weeks. Everything else can go.
    public static func keep(_ dates: [Date], daily: Int = 7, weekly: Int = 4, calendar: Calendar) -> Set<Date> {
        let newestFirst = dates.sorted(by: >)
        var kept = Set(newestFirst.prefix(daily))
        var weeks: [DateComponents] = []
        for date in newestFirst.dropFirst(daily) {
            let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            guard !weeks.contains(week) else { continue }
            guard weeks.count < weekly else { break }
            weeks.append(week)
            kept.insert(date)
        }
        return kept
    }
}
