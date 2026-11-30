//
//  WordingPluralTests.swift
//  Nokael Money
//
//  Counts in the app's words use the string catalog's plural forms, so one item
//  never reads "1 items". Checked against the app's own catalog.
//

import Foundation
import Testing
@testable import PersonalFinanceApp

struct WordingPluralTests {
    @Test func automaticItemsToCheck() {
        let one = 1, three = 3
        #expect(String(localized: "\(one) automatic items to check") == "1 automatic item to check")
        #expect(String(localized: "\(three) automatic items to check") == "3 automatic items to check")
    }

    @Test func itemsSavedHereOnChangeType() {
        let one = 1, three = 3
        #expect(String(localized: "\(one) items are saved here. Move them to") == "1 item is saved here. Move it to")
        #expect(String(localized: "\(three) items are saved here. Move them to") == "3 items are saved here. Move them to")
    }
}
