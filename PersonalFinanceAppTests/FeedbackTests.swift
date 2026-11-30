//
//  FeedbackTests.swift
//  Nokael Money
//
//  What goes in a feedback email. Made-up messages only.
//

import Foundation
import Testing
@testable import PersonalFinanceApp

@MainActor
struct FeedbackTests {
    @Test("The email has the kind, the words and the versions, and nothing else")
    func email() throws {
        let words = "أريد ميزة & 50% + more?\nSecond line #1"
        let message = try #require(Feedback.make(.idea, "  \(words)\n"))
        let url = try #require(message.mailURL)
        #expect(url.absoluteString.hasPrefix("mailto:money@nokael.com?subject="))
        #expect(!url.absoluteString.contains("+"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["subject", "body"])
        #expect(items[0].value == "Nokael Money: Idea")
        #expect(items[1].value == "\(words)\n\n\(message.versions)")
        #expect(message.versions.hasPrefix("App "))
        #expect(message.versions.components(separatedBy: " · ").count == 3)
    }

    @Test("Nothing to send, or too long, makes no email")
    func limits() {
        #expect(Feedback.make(.problem, " \n ") == nil)
        #expect(Feedback.make(.problem, String(repeating: "a", count: 2000))?.mailURL != nil)
        #expect(Feedback.make(.problem, String(repeating: "ب", count: 2000))?.mailURL != nil)
        #expect(Feedback.make(.problem, String(repeating: "a", count: 2001)) == nil)
    }

    @Test("Each kind has its own subject")
    func kinds() {
        let subjects = Feedback.Kind.allCases.compactMap { Feedback.make($0, "Hello")?.subject }
        #expect(subjects == ["Nokael Money: Idea", "Nokael Money: Problem", "Nokael Money: Complaint"])
    }
}
