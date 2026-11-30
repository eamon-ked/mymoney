//
//  PlusAsks.swift
//  Nokael Money
//
//  When to ask someone on the free app to try Nokael Plus: right after setup,
//  on their third and seventh day, after good moments (payments saved, a
//  statement brought in), and every few days when they come back. Never to
//  someone with Plus, never during setup, and at most once a day.
//

import Foundation

/// Why the Plus offer is showing, which picks its headline
enum PlusMoment: Hashable {
    case afterSetup, day3, day7, imported, onOpen
    /// Payments saved so far
    case milestone(Int)

    var key: String {
        switch self {
        case .afterSetup: "afterSetup"
        case .day3: "day3"
        case .day7: "day7"
        case .imported: "imported"
        case .onOpen: "onOpen"
        case .milestone(let n): "milestone-\(n)"
        }
    }

    var headline: String {
        switch self {
        case .afterSetup: "You're set up. Try Plus free for a week."
        case .milestone(let n): "\(n) payments saved. Let Plus save them for you."
        case .imported: "Statement done. With Plus, bring one in any time."
        case .day3, .day7, .onOpen: "Get the most from Nokael Money with Plus."
        }
    }

    /// The Plus feature shown first under the headline
    var feature: PlusFeature? {
        switch self {
        case .milestone: .autoCapture
        case .imported: .statementImport
        default: nil
        }
    }
}

enum PlusAsks {
    static let milestones = [5, 10, 25, 50]
    static let daysBetweenOnOpen = 3

    struct Usage: Equatable {
        var isPlus: Bool
        /// Setup finished; nothing is asked before
        var setUp: Bool
        /// When the person first added something: an account or a payment
        var firstUse: Date?
        /// Payments they added (starting balances don't count)
        var entries: Int
        var lastImport: Date?
    }

    struct Memory: Equatable {
        var shown: Set<String> = []
        var lastShown: Date?
        var lastImportSeen: Date?
    }

    static func next(_ usage: Usage, memory: Memory, now: Date, calendar: Calendar = .current) -> PlusMoment? {
        guard !usage.isPlus, usage.setUp else { return nil }
        func days(since date: Date?) -> Int {
            guard let date else { return .max }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }
        // One a day at most
        guard days(since: memory.lastShown) >= 1 else { return nil }

        if !memory.shown.contains(PlusMoment.afterSetup.key) { return .afterSetup }
        let age = days(since: usage.firstUse)
        if usage.firstUse != nil {
            if age >= 7, !memory.shown.contains(PlusMoment.day7.key) { return .day7 }
            if age >= 3, age < 7, !memory.shown.contains(PlusMoment.day3.key) { return .day3 }
        }
        if let reached = milestones.last(where: { $0 <= usage.entries }), !memory.shown.contains(PlusMoment.milestone(reached).key) {
            return .milestone(reached)
        }
        if let imported = usage.lastImport, imported > (memory.lastImportSeen ?? .distantPast) { return .imported }
        if days(since: memory.lastShown) >= daysBetweenOnOpen { return .onOpen }
        return nil
    }
}

/// The Plus asks' memory, kept on this iPhone only
enum PlusAskMemory {
    private static var d: UserDefaults { .standard }
    private enum Key { static let shown = "plusAskShown", last = "plusAskLast", importSeen = "plusAskImportSeen" }

    static var memory: PlusAsks.Memory {
        PlusAsks.Memory(shown: Set(d.stringArray(forKey: Key.shown) ?? []),
                        lastShown: d.object(forKey: Key.last) as? Date,
                        lastImportSeen: d.object(forKey: Key.importSeen) as? Date)
    }

    /// Showing one counts the moments it stands for: the seventh day also covers the third,
    /// and a milestone covers the smaller ones passed on the way
    static func shown(_ moment: PlusMoment, usage: PlusAsks.Usage, now: Date = .now) {
        var keys = Set(d.stringArray(forKey: Key.shown) ?? [])
        keys.insert(moment.key)
        if moment == .day7 { keys.insert(PlusMoment.day3.key) }
        for m in PlusAsks.milestones where m <= usage.entries { keys.insert(PlusMoment.milestone(m).key) }
        d.set(Array(keys), forKey: Key.shown)
        d.set(now, forKey: Key.last)
        if let imported = usage.lastImport { d.set(imported, forKey: Key.importSeen) }
    }

    /// Shown today, so the rating and tell-a-friend asks wait
    static func shownToday(now: Date = .now, calendar: Calendar = .current) -> Bool {
        (d.object(forKey: Key.last) as? Date).map { calendar.isDate($0, inSameDayAs: now) } ?? false
    }
}
