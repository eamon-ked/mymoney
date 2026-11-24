//
//  ShareViewController.swift
//  NokaelShare
//
//  "Nokael Money" in the Share menu: select a bank message in Messages (or any app), tap Share, and it's
//  passed to the app. The extension only keeps the text in the shared inbox; the app reads and saves it
//  the next time it opens, the same way as a captured bank message. Nothing here touches the money data.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import NokaelCore

final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let screen = UIHostingController(rootView: ShareScreen(state: state) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(screen)
        screen.view.frame = view.bounds
        screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(screen.view)
        screen.didMove(toParent: self)
        Task { await load() }
    }

    private func load() async {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        var text = items.compactMap { $0.attributedContentText?.string }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if text == nil {
            for provider in items.flatMap({ $0.attachments ?? [] }) where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let found = await Self.text(from: provider) { text = found; break }
            }
        }
        guard let text, SharedInbox.standard.add(text) else { state.result = .nothing; return }
        state.text = text
        state.result = .sent
    }

    private static func text(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { done in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
                switch item {
                case let string as String: done.resume(returning: string)
                case let data as Data: done.resume(returning: String(data: data, encoding: .utf8))
                case let url as URL: done.resume(returning: try? String(contentsOf: url, encoding: .utf8))
                default: done.resume(returning: nil)
                }
            }
        }
    }
}

@MainActor @Observable
final class ShareState {
    enum Result { case reading, sent, nothing }
    var result = Result.reading
    var text = ""
}

struct ShareScreen: View {
    let state: ShareState
    let done: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                switch state.result {
                case .reading:
                    ProgressView().frame(maxWidth: .infinity)
                case .sent:
                    Label("Sent to Nokael Money", systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.green)
                    Text("Open Nokael Money. It will read this message and save the payment.")
                        .font(.body)
                    Text(state.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                case .nothing:
                    Label("No text to send", systemImage: "exclamationmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Select the words of the bank message, then tap Share.")
                        .font(.body)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("Nokael Money")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done).disabled(state.result == .reading)
                }
            }
        }
    }
}
