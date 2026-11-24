//
//  SharedInbox.swift
//  NokaelCore
//
//  Bank messages the person shared to Nokael Money from another app, waiting for the app to read them.
//  The Share extension only adds to this list; the app reads each one like a captured bank message
//  next time it opens, then empties the list. The extension never touches the money data itself.
//

import Foundation

public struct SharedInbox: Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var text: String
        public var sharedAt: Date

        public init(text: String, sharedAt: Date) {
            self.text = text
            self.sharedAt = sharedAt
        }
    }

    /// Longer than any bank message; a whole shared page is cut down to this
    public static let longest = 2_000
    /// Kept at most, oldest dropped first, so a stuck list can't grow forever
    public static let most = 50

    public let url: URL?

    public init(url: URL?) { self.url = url }

    /// The shared list in the app group, used by the app and the extension
    public static var standard: SharedInbox {
        SharedInbox(url: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSummary.appGroup)?
            .appendingPathComponent("shared-messages.json"))
    }

    public func items() -> [Item] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    /// Adds a message; false when there was nothing in it to add or it couldn't be written
    @discardableResult
    public func add(_ text: String, at date: Date = Date()) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url else { return false }
        var list = items()
        list.append(Item(text: String(trimmed.prefix(Self.longest)), sharedAt: date))
        if list.count > Self.most { list.removeFirst(list.count - Self.most) }
        do {
            try JSONEncoder().encode(list).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    /// Everything waiting, oldest first, and an empty list left behind
    public func take() -> [Item] {
        let list = items()
        if let url, !list.isEmpty { try? FileManager.default.removeItem(at: url) }
        return list
    }
}
