//
//  ReceivedBudget.swift
//  NokaelCore
//
//  A budget someone shared that you chose to keep as theirs: shown on its own under "Shared with you",
//  never mixed into your own budget, totals or safe to spend. A newer one from the same person for the
//  same month replaces the older one.
//

import Foundation

public struct ReceivedBudget: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var from: String
    public var currency: String
    public var month: String
    public var lines: [BudgetLink.Line]
    public var receivedAt: Date
    /// The month of your own budget it was added to, if you added it. The breakdown here stays as they
    /// shared it, whatever you change in your budget afterwards.
    public var addedTo: String?

    public init(id: UUID = UUID(), link: BudgetLink, receivedAt: Date, addedTo: String? = nil) {
        self.id = id
        from = link.from
        currency = link.currency
        month = link.month
        lines = link.lines
        self.receivedAt = receivedAt
        self.addedTo = addedTo
    }

    public var link: BudgetLink { BudgetLink(from: from, currency: currency, month: month, lines: lines) }
    public var total: Decimal { lines.reduce(0) { $0 + $1.amount } }

    /// The name to show: theirs, or "Someone" when they hadn't set one
    public var title: String { from.isEmpty ? "Someone" : from }

    func isSame(as other: ReceivedBudget) -> Bool {
        month == other.month && from.trimmingCharacters(in: .whitespaces)
            .compare(other.from.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// The list with this one added: a budget from the same person for the same month is replaced, keeping
    /// its place. Newest months first, then by name.
    public static func keeping(_ new: ReceivedBudget, in list: [ReceivedBudget]) -> [ReceivedBudget] {
        var result = list
        if let index = result.firstIndex(where: { $0.isSame(as: new) }) {
            var replacing = new
            replacing.id = result[index].id
            result[index] = replacing
        } else {
            result.append(new)
        }
        return result.sorted { ($0.month, $1.title.lowercased()) > ($1.month, $0.title.lowercased()) }
    }
}

/// Where received budgets are kept on this phone: a small file, or only in memory for demos and tests
public final class ReceivedBudgetFile: @unchecked Sendable {
    public let url: URL?
    private var memory: [ReceivedBudget] = []
    private let lock = NSLock()

    public init(url: URL?) { self.url = url }

    public func load() -> [ReceivedBudget] {
        lock.lock(); defer { lock.unlock() }
        guard let url else { return memory }
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ReceivedBudget].self, from: data)) ?? []
    }

    public func save(_ list: [ReceivedBudget]) throws {
        lock.lock(); defer { lock.unlock() }
        guard let url else { memory = list; return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
