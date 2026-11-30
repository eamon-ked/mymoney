//
//  RedesignAsks.swift
//  Nokael Money
//
//  The occasional asks: Apple's own rating prompt, and a small "tell a friend" sheet.
//  `GentleAsks` decides when; this only shows them, on Home, when nothing else is open.
//

import SwiftUI
import StoreKit

extension Redesign {
    static let tellAFriendMessage = String(localized: "I use Nokael Money to budget from my statements, without linking my bank. Your first month of Nokael Plus is free:")

    /// Checks on Home, a moment after it settles, whether to ask for anything
    struct GentleAskTrigger: ViewModifier {
        let quiet: Bool
        @Environment(AppModel.self) private var app
        @Environment(\.requestReview) private var requestReview
        @Environment(\.scenePhase) private var phase
        @State private var askingFriend = false

        func body(content: Content) -> some View {
            content
                .task(id: phase) { await check() }
                .sheet(isPresented: $askingFriend) {
                    TellAFriendSheet()
                        .presentationDetents([.medium])
                        .preferredColorScheme(app.dark.map { $0 ? .dark : .light })
                }
        }

        private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

        private var plusUsage: PlusAsks.Usage {
            let s = app.snapshot
            let own = s.entryRecords.filter { $0.status == .posted && $0.kind != .openingBalance }
            let firstUse = (s.accounts.map(\.createdAt) + own.map(\.createdAt)).min()
            return PlusAsks.Usage(isPlus: app.isPlus, setUp: s.settings.onboardingDone, firstUse: firstUse,
                                  entries: own.count, lastImport: s.settings.lastStatementImportAt)
        }

        private var calm: Bool { !quiet && app.tab == .home && app.sheet == nil && app.pages.isEmpty && !app.actionsOpen }

        private func check() async {
            guard phase == .active else { return }
            var ask: GentleAsks.Ask?
            #if DEBUG
            if CommandLine.arguments.contains("-askFriend") { ask = .tellAFriend }
            #endif
            if ask == nil {
                let automated = CommandLine.arguments.contains("-uiTesting") || CommandLine.arguments.contains("-demoData")
                #if DEBUG
                let forcedOffer = CommandLine.arguments.contains("-askPlus")
                #else
                let forcedOffer = false
                #endif
                guard !automated || forcedOffer else { return }
                // Plus comes first; the rating and friend asks wait for a day without it
                let usage = plusUsage
                if let moment = forcedOffer ? .afterSetup : PlusAsks.next(usage, memory: PlusAskMemory.memory, now: .now) {
                    guard calm else { return }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, calm else { return }
                    if !forcedOffer { PlusAskMemory.shown(moment, usage: usage) }
                    app.open(.plusOffer(moment))
                    return
                }
                guard !PlusAskMemory.shownToday() else { return }
                ask = GentleAsks.next(usage: GentleAsks.usage(app.snapshot.entryRecords), history: GentleAskMemory.history,
                                      version: version, now: .now)
            }
            guard let ask, calm else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, calm else { return }
            GentleAskMemory.asked(ask, version: version)
            switch ask {
            case .rating: requestReview()
            case .tellAFriend: askingFriend = true
            }
        }
    }

    /// "Know someone who'd like this?" Share, not now, or don't ask again
    struct TellAFriendSheet: View {
        @Environment(\.dismiss) private var dismiss
        @State private var shared = false

        var body: some View {
            VStack(spacing: 0) {
                Image(systemName: "heart")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Theme.primary)
                    .frame(width: 52, height: 52)
                    .background(Theme.primary.opacity(0.08), in: Circle())
                    .padding(.bottom, 16)
                Text("Know someone who'd like this?").rdText(.title).multilineTextAlignment(.center)
                Text("Share Nokael Money with a friend. If they're new to Nokael Plus, their first month is free.")
                    .rdText(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    .padding(.top, 8)
                Spacer(minLength: 20)
                ShareLink(item: Redesign.friendLink, subject: Text("Nokael Money"), message: Text(Redesign.tellAFriendMessage)) {
                    Text(shared ? "Share again" : "Share with a friend").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .simultaneousGesture(TapGesture().onEnded { shared = true; GentleAskMemory.friendDone() })
                .accessibilityIdentifier("askShare")
                Button(shared ? "Done" : "Not now") { dismiss() }
                    .buttonStyle(QuietButtonStyle())
                    .padding(.top, 10)
                    .accessibilityIdentifier("askNotNow")
                if !shared {
                    Button("Don't ask again") { GentleAskMemory.friendDone(); dismiss() }
                        .rdText(.caption).foregroundStyle(Theme.muted)
                        .padding(.top, 12)
                        .accessibilityIdentifier("askNever")
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background(Theme.background.ignoresSafeArea())
        }
    }
}
