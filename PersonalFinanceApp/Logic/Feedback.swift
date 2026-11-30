//
//  Feedback.swift
//  Nokael Money
//
//  What a person can choose to email us: an idea, a problem or a complaint. The app fills in
//  their words, the app version, the iOS version and the phone model, and nothing from their
//  accounts. It leaves the phone only when they send it from their own email app.
//

import Foundation
import UIKit

struct Feedback: Equatable {
    enum Kind: String, CaseIterable {
        case idea, problem, complaint

        var title: String {
            switch self {
            case .idea: "Idea"
            case .problem: "Problem"
            case .complaint: "Complaint"
            }
        }
    }

    let kind: Kind
    let text: String
    /// "App 2.2 (5) · iOS 27.1 · iPhone17,1"
    let versions: String

    static let address = ImportReport.address
    /// Short enough for a mail link, in any language
    static let maxLength = 2000

    /// The message as it goes into the email, or nil when there's nothing to send or it's too long
    @MainActor
    static func make(_ kind: Kind, _ text: String) -> Feedback? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.unicodeScalars.count <= maxLength else { return nil }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return Feedback(kind: kind, text: words,
                        versions: "App \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(ImportReport.model())")
    }

    var subject: String { "Nokael Money: \(kind.title)" }
    var body: String { "\(text)\n\n\(versions)" }

    /// The email, ready to open in the person's email app
    var mailURL: URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = Self.address
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        // Some email apps read a plain + as a space
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }
}
