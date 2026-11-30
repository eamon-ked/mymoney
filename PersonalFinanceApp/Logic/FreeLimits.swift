//
//  FreeLimits.swift
//  Nokael Money
//
//  What the free app allows: 3 accounts and 5 bills, the first ones added.
//  Anything beyond stays visible and keeps counting in balances and safe to
//  spend, so the numbers stay true; it just can't be changed without Plus.
//

import Foundation
import NokaelCore

extension FreePlan {
    /// Bank, cash, savings, card and investment accounts. People and loans don't count.
    static let accounts = 3
    /// Bills and expected income. A loan's own payment doesn't count.
    static let bills = 5
}

/// Something the free app may stop, to ask for Plus instead
enum FreeGate: Equatable {
    case newAccount
    case account(UUID)
    case newBill
    case bill(UUID)
    case export
}

@MainActor
struct FreeLimits {
    let snapshot: FinanceSnapshot

    /// The accounts the limit counts, oldest first
    var countedAccounts: [LedgerAccountRecord] {
        snapshot.accounts.filter { Self.counts($0.kind) }.sorted { ($0.createdAt, $0.sortOrder) < ($1.createdAt, $1.sortOrder) }
    }

    static func counts(_ kind: AccountKind) -> Bool {
        [.cash, .bank, .savings, .creditCard, .investment, .otherAsset].contains(kind)
    }

    /// The bills the limit counts, oldest first
    var countedBills: [PlannedItemRecord] {
        snapshot.items.filter { $0.debtId == nil }.compactMap { snapshot.itemRecords[$0.id] }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    /// Accounts past the free limit: still shown and counted, but locked
    var lockedAccounts: Set<UUID> { Set(countedAccounts.dropFirst(FreePlan.accounts).map(\.id)) }
    var lockedBills: Set<UUID> { Set(countedBills.dropFirst(FreePlan.bills).map(\.id)) }

    /// Whether a free user may do this
    func allows(_ gate: FreeGate) -> Bool {
        switch gate {
        case .newAccount: countedAccounts.count < FreePlan.accounts
        case .account(let id): !lockedAccounts.contains(id)
        case .newBill: countedBills.count < FreePlan.bills
        case .bill(let id): !lockedBills.contains(id)
        case .export: false
        }
    }

    /// The paywall that explains the limit
    static func feature(for gate: FreeGate) -> PlusFeature {
        switch gate {
        case .newAccount, .account: .moreAccounts
        case .newBill, .bill: .moreBills
        case .export: .exportBackup
        }
    }
}
