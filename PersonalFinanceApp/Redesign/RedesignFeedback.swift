//
//  RedesignFeedback.swift
//  Nokael Money
//
//  Send feedback by email: an idea, a problem or a complaint, with what goes in the email shown first.
//

import SwiftUI

extension Redesign {
    struct FeedbackPage: View {
        @Environment(\.openURL) private var openURL
        @State private var kind = Feedback.Kind.idea
        @State private var text = ""
        @State private var noMail = false

        var body: some View {
            let message = Feedback.make(kind, text)
            VStack(alignment: .leading, spacing: 16) {
                Text("Tell us what you think").rdText(.heading)
                Text("Ask for something new, tell us what's not working, or make a complaint.").rdText(.body)

                Pills(options: Feedback.Kind.allCases.map(\.title),
                      selection: Binding(get: { kind.title },
                                         set: { title in kind = Feedback.Kind.allCases.first { $0.title == title } ?? kind }))

                Field(label: "Your message") {
                    TextField("Write in any language", text: $text, axis: .vertical)
                        .lineLimit(5...12).padding(.vertical, 12)
                        .accessibilityIdentifier("feedbackText")
                }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > Feedback.maxLength {
                    Text("This is too long. Please make it shorter.").rdText(.caption).foregroundStyle(Theme.destructive)
                }
                Label("Don't write card numbers, passwords or account numbers.", systemImage: "lock")
                    .rdText(.detail).foregroundStyle(Theme.muted)

                if let message {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("This goes in your email").rdText(.section)
                        Text(verbatim: "\(message.subject)\n\n\(message.body)")
                            .rdText(.detail).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("feedbackPreview")
                    }
                    .rdPanel()
                }
                if noMail {
                    Text("No email app is set up. Use Share instead, or email us at \(Feedback.address).")
                        .rdText(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
                }
                Button {
                    guard let url = message?.mailURL else { return }
                    openURL(url) { opened in noMail = !opened }
                } label: { Label("Write the email", systemImage: "envelope") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(message == nil)
                    .accessibilityIdentifier("sendFeedback")
                if let message {
                    ShareLink(item: message.body, subject: Text(verbatim: message.subject)) {
                        Label("Share another way", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                Redesign.footnote("Nothing is sent until you send the email yourself. We'll see your email address, so we can reply. The app adds nothing from your accounts.")
            }
        }
    }
}
