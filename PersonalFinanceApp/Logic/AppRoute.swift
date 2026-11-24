//
//  AppRoute.swift
//  Nokael Money
//
//  The places the app can be asked to open from outside a screen: a tapped
//  notification, a widget or a Control Center button. Whatever the screens look like,
//  the root view handles every AppRoute and clears `AppRouter.shared.pending`.
//

import Foundation
import NokaelCore

enum AppTab: Hashable { case home, budget, activity, accounts, reports }

enum AppRoute: Equatable {
    case tab(AppTab)
    /// Bills and expected income, from a tapped bill reminder
    case bills
    /// A saved entry, to check or change: a purchase announced while the app was closed
    case entry(UUID)
    /// Add spending by hand, with the shop filled in: one that couldn't be saved by itself
    case addExpense(memo: String)
    case payday, forecast, backup, importStatement
    /// Money with a person
    case person(UUID)
    /// How safe to spend is worked out, from the widget's amount
    case breakdown
    /// Someone's reminder of what you owe them, to add to the app
    case owe(OweLink)
    /// A budget someone shared
    case budget(BudgetLink)

    /// A link from a widget or Control Center button
    init?(url: URL) {
        if let link = OweLink(url: url) { self = .owe(link); return }
        if let link = BudgetLink(url: url) { self = .budget(link); return }
        switch WidgetLink(url: url) {
        case .breakdown: self = .breakdown
        case .bills: self = .bills
        case .addExpense: self = .addExpense(memo: "")
        case nil: return nil
        }
    }
}

/// Holds a route until the screens are ready for it, so a reminder tapped
/// while the app was closed still opens the right place once it has launched
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var pending: AppRoute?

    func open(_ route: AppRoute) { pending = route }
}

/// "I received my salary": opens Payday, with the amount the person said if any
struct PaydayRequest: Identifiable {
    let id = UUID()
    let said: Money?
}
