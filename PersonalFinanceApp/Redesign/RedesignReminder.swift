//
//  RedesignReminder.swift
//  Nokael Money
//
//  A friendly reminder of what someone owes you, to send them: a calm card in Nokael's colours and a
//  short message, shared through the person's own Messages, WhatsApp or mail. Nothing is sent by the app.
//

import SwiftUI
import NokaelCore

extension Redesign {
    /// The App Store page, so whoever gets a reminder can find the app
    static let appStoreLink = URL(string: "https://apps.apple.com/app/id6749822478")!

    /// "Remind Sam": shares a card and a message saying what they owe, on a person who owes you
    struct OweReminder: View {
        let person: LedgerAccountRecord
        @Environment(AppModel.self) private var app

        var body: some View {
            let owed = app.snapshot.balance(person.id)
            if owed.isPositive {
                let card = ReminderCard(name: person.name, amount: app.money(owed, revealed: true),
                                        due: person.owedBackBy.map { app.fullDay($0) }, from: app.store.settings.displayName)
                let image = card.image()
                ShareLink(item: image, subject: Text("A friendly reminder"), message: Text(message(owed)),
                          preview: SharePreview("What \(person.name) owes", image: image)) {
                    Label("Remind \(person.name)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityIdentifier("remindPerson")
            }
        }

        private func message(_ owed: Money) -> String {
            let due = person.owedBackBy.map { " by \(app.fullDay($0))" } ?? ""
            let link = OweLink(amount: owed.decimal, currency: owed.currency, name: app.store.settings.displayName,
                               payBackBy: person.owedBackBy)
            return "Hi \(person.name), a friendly reminder about the \(app.money(owed, revealed: true)) you owe me. "
                + "Could you pay it back\(due)? Thanks!\n\nTap to add it to your Nokael Money: \(link.url.absoluteString)"
        }
    }

    /// The card itself, always in light colours so it looks the same in any chat
    struct ReminderCard: View {
        let name: String
        let amount: String
        let due: String?
        let from: String

        private let green = Color(red: 0.204, green: 0.298, blue: 0.239)      // Nokael's deep green
        private let cream = Color(red: 0.965, green: 0.961, blue: 0.941)
        private let sage = Color(red: 0.659, green: 0.722, blue: 0.627)

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "leaf").font(.system(size: 20, weight: .light))
                    Text("Nokael Money").font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(green)

                Spacer(minLength: 28)
                Text("Hi \(name),").font(.system(size: 20)).foregroundStyle(green.opacity(0.8))
                Text("a friendly reminder").font(.system(size: 20)).foregroundStyle(green.opacity(0.8))
                Text(amount)
                    .font(.system(size: 44, weight: .semibold)).tracking(-1).monospacedDigit()
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .foregroundStyle(green)
                    .padding(.top, 14)
                Text(from.trimmingCharacters(in: .whitespaces).isEmpty ? "you owe me" : "you owe \(from.trimmingCharacters(in: .whitespaces))")
                    .font(.system(size: 17)).foregroundStyle(green.opacity(0.75))
                if let due {
                    Text("Due by \(due)")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(green)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(sage.opacity(0.45), in: Capsule())
                        .padding(.top, 14)
                }
                Spacer(minLength: 28)
                Rectangle().fill(green.opacity(0.15)).frame(height: 1)
                Text("Kept track of with Nokael Money · on the App Store")
                    .font(.system(size: 12)).foregroundStyle(green.opacity(0.65))
                    .padding(.top, 12)
            }
            .padding(28)
            .frame(width: 360, height: 400, alignment: .topLeading)
            .background(
                LinearGradient(colors: [cream, Color(red: 0.918, green: 0.933, blue: 0.894)], startPoint: .top, endPoint: .bottom)
            )
            .environment(\.colorScheme, .light)
        }

        /// A sharp picture of the card to send
        @MainActor func image() -> Image {
            let renderer = ImageRenderer(content: self)
            renderer.scale = 3
            return renderer.uiImage.map { Image(uiImage: $0) } ?? Image(systemName: "leaf")
        }
    }
}

extension Redesign {
    /// Opened from the link in someone's reminder: adds what you owe them, once you say it's right.
    /// The link holds the whole amount, so a newer reminder brings the total up to date rather than adding again.
    struct OweLinkForm: View {
        let link: OweLink
        @Environment(AppModel.self) private var app
        @State private var personId: UUID?
        @State private var newName = ""
        @State private var amount = ""
        @State private var problem: String?
        @State private var loaded = false

        private var sameCurrency: Bool { link.currency == app.currency }
        private var linkAmount: String { MoneyFormat.string(Money(link.amount, currency: link.currency)) }
        private var who: String { link.name.isEmpty ? "Someone" : link.name }
        private var chosen: LedgerAccountRecord? { app.record(personId) }
        /// What you already owe the chosen person in the app
        private var owedNow: Decimal {
            guard let chosen else { return 0 }
            return max(-app.snapshot.balance(chosen.id).decimal, 0)
        }
        private var change: OweLink.Change? {
            guard let value = app.parse(amount), value.isPositive else { return nil }
            return OweLink.change(owedNow: owedNow, linkSays: value.decimal)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(who) says you owe them \(linkAmount).").rdText(.title)
                    if let due = link.payBackBy {
                        Text("Pay it back by \(app.fullDay(due)).").rdText(.detail).foregroundStyle(Theme.muted)
                    }
                }
                Field(label: "Who is it?") {
                    Choice(value: $personId, options: [nil] + app.lent.map { Optional($0.id) }) { id in
                        id.map { app.accountLabel($0) } ?? "Someone new"
                    }
                }
                if personId == nil {
                    Field(label: "Their name") {
                        TextField("e.g. Sam", text: $newName).accessibilityIdentifier("owePersonName")
                    }
                }
                AmountBox(label: "What you owe them in all, in \(app.currency)", text: $amount, autofocus: false, identifier: "oweAmount")
                if !sameCurrency {
                    Redesign.explainer("They wrote \(linkAmount). Your app uses \(app.currency), so enter it in \(app.currency).")
                }
                if let chosen, owedNow > 0 {
                    Redesign.explainer("You already owe \(app.accountLabel(chosen.id)) \(app.money(owedNow)) in the app.")
                }
                Redesign.footnote(footnote)
                Problem(text: problem)
                Button(buttonTitle, action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("saveOweLink")
                Button("Not now") { app.close() }
                    .buttonStyle(QuietButtonStyle())
            }
            .onAppear(perform: load)
        }

        private var buttonTitle: String {
            switch change {
            case .same: "Done"
            case .lower: "Lower what I owe"
            case .add where owedNow > 0: "Add to what I owe"
            default: "Add what I owe"
            }
        }

        private var footnote: String {
            let name = chosen.map { app.accountLabel($0.id) } ?? (newName.isEmpty ? "them" : newName)
            switch change {
            case .add(let more) where owedNow > 0:
                return "Adds \(app.money(more)), so you owe \(name) \(amountText) in all. Your account balances stay as they are."
            case .lower(let less):
                return "Lowers what you owe \(name) by \(app.money(less)), to \(amountText). Your account balances stay as they are."
            case .same:
                return "This is already in your app. Nothing changes."
            default:
                return "Shows that you owe \(name) this money. Your account balances stay as they are."
            }
        }

        private var amountText: String { app.parse(amount).map { app.money($0) } ?? "" }

        private func load() {
            guard !loaded else { return }
            loaded = true
            let name = link.name.lowercased()
            personId = name.isEmpty ? nil : app.lent.first { app.accountLabel($0.id).lowercased() == name }?.id
            newName = link.name
            if sameCurrency { amount = MoneyFormat.editable(Money(link.amount, currency: link.currency)) }
        }

        private func save() {
            guard let value = app.parse(amount), value.isPositive else { problem = "Enter what you owe them."; return }
            let name = newName.trimmingCharacters(in: .whitespaces)
            if chosen == nil && name.isEmpty { problem = "Add their name."; return }
            let change = OweLink.change(owedNow: owedNow, linkSays: value.decimal)
            guard change != .same else { app.close(); return }
            var savedId: UUID?
            problem = app.attempt("Saved. It shows under People.") {
                let person = try chosen ?? app.store.lentAccount(named: name)
                switch change {
                case .add(let more):
                    try app.store.changeOwed(app.money(from: more).negated, person: person.id, date: app.today,
                                             memo: "Owed to \(person.name), from their reminder")
                case .lower(let less):
                    try app.store.changeOwed(app.money(from: less), person: person.id, date: app.today,
                                             memo: "Lowered to match \(person.name)'s reminder")
                case .same:
                    break
                }
                if let due = link.payBackBy, due >= app.today { try app.store.setOwedBackBy(due, for: person.id) }
                savedId = person.id
            }
            if problem == nil, let savedId { app.open(.account(savedId)) }
        }
    }
}
