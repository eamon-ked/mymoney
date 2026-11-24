//
//  GentleAsksTests.swift
//  When the app asks for a rating or to tell a friend. Made-up usage only.
//

import XCTest
@testable import PersonalFinanceApp

final class GentleAsksTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: now)! }
    private let busy = GentleAsks.Usage(activeDays: 10, entries: 40)

    private func next(_ usage: GentleAsks.Usage, _ history: GentleAsks.History = .init(), version: String = "2.2") -> GentleAsks.Ask? {
        GentleAsks.next(usage: usage, history: history, version: version, now: now, calendar: cal)
    }

    func testNewPeopleAreNeverAsked() {
        XCTAssertNil(next(.init(activeDays: 1, entries: 200)), "A big import on day one isn't use")
        XCTAssertNil(next(.init(activeDays: 4, entries: 30)))
        XCTAssertNil(next(.init(activeDays: 9, entries: 10)))
    }

    func testRatingFirstThenOncePerVersion() {
        XCTAssertEqual(next(.init(activeDays: 5, entries: 15)), .rating)
        let rated = GentleAsks.History(lastAsk: ago(30), ratedVersion: "2.2")
        XCTAssertEqual(next(busy, rated), .tellAFriend, "Already rated this version, so the friend ask can come")
        XCTAssertEqual(next(busy, rated, version: "2.3"), .rating, "A new version may ask again")
    }

    func testTwoWeeksBetweenAnyAsks() {
        let justRated = GentleAsks.History(lastAsk: ago(3), ratedVersion: "2.2")
        XCTAssertNil(next(busy, justRated))
        XCTAssertEqual(next(busy, .init(lastAsk: ago(14), ratedVersion: "2.2")), .tellAFriend)
    }

    func testFriendAskIsRareAndStops() {
        let base = GentleAsks.History(lastAsk: ago(20), ratedVersion: "2.2")
        var h = base; h.friendAsks = 1; h.lastFriendAsk = ago(20)
        XCTAssertNil(next(busy, h), "45 days between friend asks")
        h.lastFriendAsk = ago(45)
        XCTAssertEqual(next(busy, h), .tellAFriend)
        h.friendAsks = 3
        XCTAssertNil(next(busy, h), "Three times at most")
        var done = base; done.friendDone = true
        XCTAssertNil(next(busy, done), "Shared already or said don't ask again")
    }

    func testUsageCountsDifferentDays() {
        let dates = [now, now.addingTimeInterval(60), ago(1), ago(1), ago(7)]
        XCTAssertEqual(GentleAsks.usage(addedOn: dates, calendar: cal), .init(activeDays: 3, entries: 5))
    }
}
