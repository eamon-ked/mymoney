//
//  GentleAsks.swift
//  Nokael Money
//
//  When to ask for a rating or to tell a friend. Rarely, and only once
//  someone has really used the app: on several different days, with entries of their own.
//  Never both close together, and never again after "Don't ask again" or a share.
//

import Foundation

enum GentleAsks {
    enum Ask: Equatable { case rating, tellAFriend }

    /// How much the person has used the app, from their own entries
    struct Usage: Equatable {
        /// Different days they added something on
        var activeDays: Int
        /// Entries they added (starting balances don't count)
        var entries: Int
    }

    /// What was asked before
    struct History: Equatable {
        var lastAsk: Date?
        /// The app version a rating was last asked in
        var ratedVersion: String?
        var friendAsks: Int = 0
        var lastFriendAsk: Date?
        /// Shared the app already, or said not to ask again
        var friendDone: Bool = false
    }

    /// Usage from when the person's own entries were added
    static func usage(addedOn dates: [Date], calendar: Calendar = .current) -> Usage {
        Usage(activeDays: Set(dates.map { calendar.startOfDay(for: $0) }).count, entries: dates.count)
    }

    static func usage(_ records: [EntryRecord], calendar: Calendar = .current) -> Usage {
        usage(addedOn: records.filter { $0.status == .posted && $0.kind != .openingBalance }.map(\.createdAt), calendar: calendar)
    }

    static let daysBetweenAsks = 14
    static let daysBetweenFriendAsks = 45
    static let maxFriendAsks = 3

    static func next(usage: Usage, history: History, version: String, now: Date, calendar: Calendar = .current) -> Ask? {
        func days(since date: Date?) -> Int {
            guard let date else { return .max }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }
        guard days(since: history.lastAsk) >= daysBetweenAsks else { return nil }

        if usage.activeDays >= 5, usage.entries >= 15, history.ratedVersion != version {
            return .rating
        }
        if !history.friendDone, history.friendAsks < maxFriendAsks,
           usage.activeDays >= 7, usage.entries >= 20,
           days(since: history.lastFriendAsk) >= daysBetweenFriendAsks {
            return .tellAFriend
        }
        return nil
    }
}

/// The asks' memory, kept on this iPhone only
enum GentleAskMemory {
    private static var d: UserDefaults { .standard }
    // "reviewAskedVersion" is shared with the rating asked after sharing a month, so it's one ask per version either way
    private enum Key { static let lastAsk = "gentleAskLast", rated = "reviewAskedVersion", friendAsks = "friendAsks",
                       lastFriend = "friendAskLast", friendDone = "friendDone" }

    static var history: GentleAsks.History {
        GentleAsks.History(lastAsk: d.object(forKey: Key.lastAsk) as? Date,
                           ratedVersion: d.string(forKey: Key.rated),
                           friendAsks: d.integer(forKey: Key.friendAsks),
                           lastFriendAsk: d.object(forKey: Key.lastFriend) as? Date,
                           friendDone: d.bool(forKey: Key.friendDone))
    }

    static func asked(_ ask: GentleAsks.Ask, version: String, now: Date = .now) {
        d.set(now, forKey: Key.lastAsk)
        switch ask {
        case .rating: d.set(version, forKey: Key.rated)
        case .tellAFriend:
            d.set(d.integer(forKey: Key.friendAsks) + 1, forKey: Key.friendAsks)
            d.set(now, forKey: Key.lastFriend)
        }
    }

    /// They shared the app, or said not to ask again
    static func friendDone() { d.set(true, forKey: Key.friendDone) }
}
