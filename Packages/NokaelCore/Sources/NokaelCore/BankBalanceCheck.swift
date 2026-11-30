//
//  BankBalanceCheck.swift
//  NokaelCore
//
//  Most bank messages end with the account's balance ("Available balance is AED 6,629.98"). When the
//  newest entry on an account came from such a message, that figure should match the app's balance. When
//  it doesn't, something was missed or read the wrong way round, and the person is asked to look.
//  Nothing is ever changed by itself.
//

import Foundation

public enum BankBalanceCheck {
    /// How far apart the bank and the app are, when that's at least one whole unit of the currency
    /// (pennies of rounding or a fee still to show are left alone). nil when they agree, or the
    /// currencies differ.
    public static func gap(bank: Money, app: Money) -> Money? {
        guard bank.currency == app.currency else { return nil }
        let gap = bank - app
        return gap.decimal.magnitude >= 1 ? gap : nil
    }
}
