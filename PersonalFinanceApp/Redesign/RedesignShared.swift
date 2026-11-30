//
//  RedesignShared.swift
//  Nokael Money
//
//  Bank messages the person shares to the app or pastes in: for a payment the automation missed, or for
//  anyone without the automation or Plus. Each is read and saved like a captured bank message, then the
//  saved entry opens so it can be checked.
//

import SwiftUI
import NokaelCore

extension Redesign.AppModel {
    /// Reads one shared or pasted message and shows what became of it. Returns the problem when nothing was saved.
    @discardableResult
    func readBankMessage(_ text: String, sharedAt: Date? = nil) async -> String? {
        let run = await CaptureService.runSharedMessage(text, sharedAt: sharedAt, store: store,
                                                        useAI: !UserDefaults.standard.bool(forKey: "noAI"))
        let datedToday = run.capture.map { !$0.dateFromMessage } ?? false
        let dateNote = datedToday ? " It has today's date. Change it if the payment was earlier." : ""
        switch run.outcome {
        case .saved(let id):
            close(); open(.transaction(id))
            toast = Redesign.Toast(message: "Saved from the bank message." + dateNote)
        case .merged(let id):
            close(); open(.transaction(id))
            toast = Redesign.Toast(message: "This payment was already saved.")
        case .joined(let id):
            close(); open(.transaction(id))
            toast = Redesign.Toast(message: "Joined with the same payment the bank told you about before.")
        case .reversed:
            toast = Redesign.Toast(message: run.outcome?.message ?? "")
        case .skipped(let reason):
            toast = Redesign.Toast(message: reason, isError: true)
            return reason
        case .needsPlus, nil:
            let reason = "No payment was found in that message."
            toast = Redesign.Toast(message: reason, isError: true)
            return reason
        }
        return nil
    }

    /// Everything shared from other apps since the app was last open, oldest first
    func readSharedInbox() async {
        for item in SharedInbox.standard.take() {
            await readBankMessage(item.text, sharedAt: item.sharedAt)
        }
    }
}

extension Redesign {
    /// Reads messages shared from other apps when the app opens or comes back to the front
    struct SharedMessageReader: ViewModifier {
        @Environment(AppModel.self) private var app
        @Environment(\.scenePhase) private var phase

        func body(content: Content) -> some View {
            content
                .task { await app.readSharedInbox() }
                .onChange(of: phase) { _, now in
                    if now == .active { Task { await app.readSharedInbox() } }
                }
        }
    }

    /// Pastes a copied bank message and reads it. Apple's paste button, so the phone doesn't ask each time.
    struct PasteBankMessage: View {
        @Environment(AppModel.self) private var app
        @State private var reading = false
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            // At the largest text sizes the paste button goes under the words, so they keep their width
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                    HStack(spacing: 10) {
                        Image(systemName: "text.bubble").foregroundStyle(Theme.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Have a bank message?").rdText(.detailStrong)
                            Text("Copy it, then paste it here.").rdText(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    if reading {
                        ProgressView()
                    } else {
                        PasteButton(payloadType: String.self) { texts in
                            guard let text = texts.first else { return }
                            Task { await read(text) }
                        }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                        .tint(Theme.primary)
                        .accessibilityIdentifier("pasteBankMessage")
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
        }

        /// Saved opens the entry in place of this form; a message with no payment says so in the toast
        @MainActor private func read(_ text: String) async {
            reading = true
            await app.readBankMessage(text)
            reading = false
        }
    }
}
