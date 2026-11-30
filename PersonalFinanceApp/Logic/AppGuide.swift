//
//  AppGuide.swift
//  Nokael Money
//
//  The Help guide's topics, kept apart from the screen that shows them. The
//  on-device model reads them too (FinanceDigest, MoneyAI) and repeats their
//  button names to people, so the steps must match the screens: when a
//  button, tab or screen is renamed or moved, change its steps here as well.
//

import Foundation
import NokaelCore

/// Something the guide can open for the person
enum GuideAction: Hashable {
    case add(AddKind)
    case importStatement
    case capture
    case captureApplePay
    case captureBank
    case tab(AppTab)
    case backup
    case payDebt
    case addLoan
    case bills
    case notifications
}

struct GuideTopic: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let steps: [String]
    let tip: String?
    let action: GuideAction?
    let actionTitle: String?
    let keywords: [String]
}

enum AppGuide {
    static let topics: [GuideTopic] = [
        GuideTopic(id: "income", title: "Add your salary or other income", symbol: "arrow.down.circle.fill",
                   steps: ["Tap + on Home, then Add Income. For your salary, tap More…, then “I got my salary”.",
                           "Enter the amount. Choose what it is, like Salary, and the account it went into.",
                           "Tap Save. Your balance and safe to spend update straight away."],
                   tip: "Paid every month? Turn on Repeats. Next month's pay then shows in Bills.",
                   action: .add(.income), actionTitle: "Add income now",
                   keywords: ["salary", "income", "paid", "pay", "received", "receive", "got", "earn", "wage", "bonus", "deposit", "money in"]),
        GuideTopic(id: "expense", title: "Add something you spent", symbol: "arrow.up.right.circle.fill",
                   steps: ["On Home, tap + at the bottom right and choose Add Expense.",
                           "Enter the amount, what it was for and the account it was paid from.",
                           "Paid for different things at once? Turn on Split across categories and give each category its part.",
                           "Tap Save."],
                   tip: "Faster: say “Log spending in Nokael Money” to Siri, then “45 at the supermarket”.",
                   action: .add(.expense), actionTitle: "Add an expense now",
                   keywords: ["spent", "spend", "expense", "bought", "buy", "purchase", "paid for", "cost", "lunch", "groceries", "split categories", "two categories"]),
        GuideTopic(id: "networth", title: "See your total after debts over time", symbol: "chart.line.uptrend.xyaxis",
                   steps: ["Open Accounts and tap Total after debts.",
                           "The chart shows what you own minus what you owe, each day. Choose 30 days, 90 days or 1 year.",
                           "Pick a date under the chart to see what you owned and owed that day."],
                   tip: "Anything dated in the future counts from that day. Accounts you've left out aren't included.",
                   action: .tab(.accounts), actionTitle: "Open Accounts",
                   keywords: ["net worth", "total after debts", "after debts", "worth", "wealth", "history", "over time", "own", "owe", "trend"]),
        GuideTopic(id: "import", title: "Import a bank statement", symbol: "square.and.arrow.down.fill",
                   steps: ["In your bank app, open Statements. Download it as CSV, Excel or PDF, and save it to Files.",
                           "In Nokael Money, open the Accounts tab and tap the account the statement is for.",
                           "Tap More, then Import a statement, then Choose file. A PDF with a password asks for it.",
                           "If the date, description or amount look wrong, tap Columns and choose the right ones.",
                           "Check the rows. Ones already recorded are skipped. Tap Add."],
                   tip: "Excel and CSV work best. A PDF works best when it's the bank's own download, not a scan or photo.",
                   action: .importStatement, actionTitle: "Import a statement now",
                   keywords: ["import", "statement", "csv", "pdf", "columns", "excel", "spreadsheet", "bank file", "download", "history", "past", "old transactions"]),
        GuideTopic(id: "importTrouble", title: "My statement won't import", symbol: "exclamationmark.triangle",
                   steps: ["Download the statement again from your bank's app or website.",
                           "Use the statement for the right account, one month at a time.",
                           "Asked for a password? Type the one your bank gave for statements, not your bank login.",
                           "Still not working? Add your payments with the + button instead."],
                   tip: "The app shows why it can't read a file. Tap Listen to hear it.",
                   action: .importStatement, actionTitle: "Try another file",
                   keywords: ["statement", "import", "won't", "can't read", "not working", "error", "failed", "problem",
                              "pdf", "csv", "password", "locked", "bank file"]),
        GuideTopic(id: "applePay", title: "Save Apple Pay purchases automatically", symbol: "wallet.pass.fill",
                   steps: ["Open the More tab, then Automatic capture, then Apple Pay.",
                           "Tap Add the Apple Pay shortcut."]
                           + applePaySetupSteps
                           + ["Pay with Apple Pay once. The purchase appears on Home under To do."],
                   tip: "Shortcuts adds the automation switched off, so you turn it on once.",
                   action: .captureApplePay, actionTitle: "Set up Apple Pay now",
                   keywords: ["apple pay", "wallet", "tap to pay", "card purchase", "transaction automation", "automation", "automatic", "auto", "card"]),
        GuideTopic(id: "bankMessages", title: "Save bank messages automatically", symbol: "message.fill",
                   steps: ["Open the More tab, then Automatic capture, then Bank messages.",
                           "Tap Add the bank alerts shortcut."]
                           + bankSetupSteps(keyword: nil)
                           + ["Then add your bank under Your banks. New purchases show in To do."],
                   tip: "iPhone doesn't let apps read old messages. For older ones, import a statement.",
                   action: .captureBank, actionTitle: "Set up bank messages now",
                   keywords: ["sms", "message", "messages", "bank alert", "alert", "text message", "message automation", "automation", "automatic", "auto", "sync"]),
        GuideTopic(id: "automationOff", title: "Purchases aren't saved automatically", symbol: "exclamationmark.arrow.circlepath",
                   steps: ["Open Shortcuts. Tap \u{2039} at the top left until you reach Library, then tap Automation.",
                           "Check the Wallet one, or the message one with your currency, is switched on.",
                           "Not listed? Add the shortcut again from More › Automatic capture."],
                   tip: "Automatic capture shows when the last purchase or message arrived, so you can see it working.",
                   action: .capture, actionTitle: "Open Automatic capture",
                   keywords: ["not working", "isn't working", "doesn't work", "not saving", "nothing saved", "not saved", "turned off", "disabled", "switch on", "turn on", "enable", "automation off", "stopped"]),
        GuideTopic(id: "loan", title: "Pay a loan or credit card", symbol: "creditcard.fill",
                   steps: ["On Home, tap + at the bottom right, choose More…, then “I paid a loan or card”.",
                           "Pick the loan or card if you have more than one.",
                           "Enter what you paid and the account it came from, then tap Save.",
                           "What you owe goes down by the payment minus interest, which is worked out for you."],
                   tip: "Or open the card or loan in the Accounts tab and tap Payment.",
                   action: .payDebt, actionTitle: "Pay a loan or card now",
                   keywords: ["loan", "car loan", "personal loan", "mortgage", "credit card", "card payment", "installment", "instalment", "emi", "debt", "owe", "repay", "repayment"]),
        GuideTopic(id: "transfer", title: "Move money between your accounts", symbol: "arrow.left.arrow.right.circle.fill",
                   steps: ["On Home, tap + at the bottom right and choose Transfer Money.",
                           "Choose where it came from and where it went, then tap Save."],
                   tip: "Paying off a credit card from your bank account is a transfer, not spending.",
                   action: .add(.transfer), actionTitle: "Add a transfer now",
                   keywords: ["transfer", "move", "credit card payment", "pay my card", "savings account", "between"]),
        GuideTopic(id: "fix", title: "Change or delete an item", symbol: "pencil.circle.fill",
                   steps: ["Open the More tab, then Activity, and tap the item.",
                           "Tap Edit to change it, or Delete at the bottom.",
                           "Every change is kept in its history."],
                   tip: nil, action: .tab(.activity), actionTitle: "Open Activity",
                   keywords: ["edit", "change", "delete", "item", "remove", "wrong", "mistake", "fix", "undo"]),
        GuideTopic(id: "balance", title: "Correct an account's balance", symbol: "slider.horizontal.3",
                   steps: ["On Home, tap + at the bottom right, choose More…, then “A balance is wrong”.",
                           "Pick the account and enter what it really holds today.",
                           "Add a short reason and tap Save."],
                   tip: "To compare with a statement instead, open the account in Accounts, tap More, then Check the balance.",
                   action: .add(.adjustment), actionTitle: "Correct a balance now",
                   keywords: ["balance", "wrong balance", "correct", "adjust", "reconcile", "check against a statement", "check the balance", "save balance", "doesn't match", "bank says"]),
        GuideTopic(id: "addLoan", title: "Add something you owe", symbol: "creditcard.fill",
                   steps: ["On Accounts, tap + at the bottom right and choose Add Debt.",
                           "Pick who you owe: a person, a loan or a credit card.",
                           "Enter what you still owe today. For a loan or card, add the monthly payment too.",
                           "Pick the day it's paid, and it's added to your bills automatically."],
                   tip: "The interest rate is optional. Each payment then lowers what you owe.",
                   action: .addLoan, actionTitle: "Add what you owe now",
                   keywords: ["add a debt", "add debt", "i owe", "owe someone", "owe a friend", "add a loan", "add my loan", "new loan", "took a loan", "got a loan", "add a card", "add credit card", "new credit card", "mortgage", "car loan", "personal loan"]),
        GuideTopic(id: "account", title: "Add a bank account or cash", symbol: "building.columns.fill",
                   steps: ["Open the Accounts tab.",
                           "Tap + at the bottom right.",
                           "Pick the type, name it, enter today's balance and tap Add."],
                   tip: nil, action: .tab(.accounts), actionTitle: "Open Accounts",
                   keywords: ["new account", "add bank", "add account", "cash", "wallet account", "savings account"]),
        GuideTopic(id: "budget", title: "Plan your spending for the month", symbol: "chart.pie.fill",
                   steps: ["Open the Budget tab.",
                           "Tap a category and enter how much you plan to spend this month.",
                           "Next month, tap Copy last month's plan. Use the month menu at the top to look back."],
                   tip: nil, action: .tab(.budget), actionTitle: "Open Budget",
                   keywords: ["budget", "plan spending", "limit", "category", "categories", "overspent", "over budget"]),
        GuideTopic(id: "bills", title: "Add a bill or expected income", symbol: "calendar.badge.plus",
                   steps: ["Open the Bills tab.",
                           "Tap + at the bottom right, then Bill or Expected income.",
                           "Enter the name, amount, date and how often it repeats, then tap Save.",
                           "When it's paid, tap it in Bills or under Upcoming Bills on Home, then tap Mark as paid."],
                   tip: "The app keeps money ready for bills before they're due.",
                   action: .bills, actionTitle: "Open Bills",
                   keywords: ["bill", "bills", "mark as paid", "mark paid", "rent", "dewa", "subscription", "due", "recurring", "every month", "expected"]),
        GuideTopic(id: "notifications", title: "Choose your notifications", symbol: "bell.badge",
                   steps: ["Open More › Settings › Notifications.",
                           "Turn each kind on or off: bills, spending as it happens, warnings and keeping things right.",
                           "Pick the time reminders come, and turn on Hide amounts to keep figures off the Lock Screen.",
                           "Press and hold a notification for its buttons: Mark paid or Skip on a bill, Change or Undo on a purchase."],
                   tip: "Everything is planned on this iPhone. Nothing about your money is sent anywhere.",
                   action: .notifications, actionTitle: "Open Notifications",
                   keywords: ["notification", "notifications", "remind", "reminder", "alert", "alerts", "badge", "lock screen", "trial"]),
        GuideTopic(id: "goal", title: "Save for something", symbol: "target",
                   steps: ["Open the Budget tab and scroll to Savings.",
                           "Tap Add, then Savings goal.",
                           "Say what you are saving for, and which account the money is in.",
                           "Choose how much to save and by when. The money must already be in that account. Tap Save.",
                           "On payday, tap + then More…, then “I got my salary”, to add to your goals."],
                   tip: "The money stays in your account. It just won't count in Safe to spend.",
                   action: .tab(.budget), actionTitle: "Open Budget",
                   keywords: ["save", "saving", "savings", "goal", "target", "set aside", "put aside", "money put aside", "put money aside", "make available", "release", "each payday", "how much to save"]),
        GuideTopic(id: "wrongBalance", title: "My balance or a loan looks wrong", symbol: "exclamationmark.bubble",
                   steps: ["Open Accounts and tap the account.",
                           "Typed the wrong balance at the start? Tap Balance wrong? Fix it, or More, then Fix opening balance.",
                           "Want it to match your bank today? Tap Check and type what your bank app shows.",
                           "Not a loan? Open it. If it asks how much is left, tap This is not a loan. Otherwise tap More, then Change type."],
                   tip: "Everything you recorded after the start stays as it is.",
                   action: .tab(.accounts), actionTitle: "Open Accounts",
                   keywords: ["wrong balance", "balance wrong", "wrong", "mistake", "loan", "not a loan", "owe", "debt", "starting amount",
                              "opening balance", "starting balance", "fix starting balance", "negative", "minus", "below zero", "fix"]),
        GuideTopic(id: "safe", title: "What “Safe to spend” means", symbol: "checkmark.shield.fill",
                   steps: ["Safe to spend = money in your spending accounts, minus bills due before payday and money you've set aside.",
                           "Tap the safe to spend figure on Home to see every part."],
                   tip: nil, action: .tab(.home), actionTitle: "Open Home",
                   keywords: ["safe to spend", "how much can i spend", "left", "afford", "worked out", "kept back", "reserved", "bills and payments", "commitments", "buffer", "extra money kept back", "for bills", "set aside", "money you have", "current cash"]),
        GuideTopic(id: "backup", title: "Back up your data", symbol: "externaldrive.fill",
                   steps: ["Open the More tab, then Backup & your data.",
                           "Tap Save a backup and keep the file in iCloud Drive or Files.",
                           "On a new iPhone, use Restore from a backup."],
                   tip: "Saving a backup file needs Nokael Plus. Restoring one is always free. The app also keeps a copy each day on this iPhone.",
                   action: .backup, actionTitle: nil,
                   keywords: ["backup", "back up", "restore", "new phone", "export", "lose", "plus", "free"]),
    ]

    // MARK: Turning on an automation

    /// The bank shortcut's name once added (the link in legal-docs/_redirects); change it here if it's renamed
    static let bankShortcutName = "Nokael Money Bank Alerts"

    /// After tapping the button that opens a shared shortcut: it brings its automation, but Shortcuts adds
    /// that switched off. These follow Shortcuts screen by screen, so the setup pages and Help agree.
    static let applePaySetupSteps = [
        "Tap Add Shortcut.",
        "Tap \u{2039} at the top left to go to Library.",
        "Tap Automation.",
        "Turn on \u{201C}When I tap a Wallet pass or payment card\u{201D}. It's near the bottom.",
    ]

    /// What the shared bank shortcut's message automations look for, one automation each. Keep in
    /// step with the shortcut the /s/bank-alerts link opens.
    static let sharedMessageKeywords: Set<String> = ["円", "¥", "JPY", "Rs", "INR", "€", "EUR", "£", "GBP", "$", "USD",
                                                     "OMR", "BHD", "KWD", "QAR", "SAR", "AED"]

    /// The same for bank messages: turn on the automation for the person's currency. A currency the
    /// shortcut doesn't cover gets an automation of its own.
    static func bankSetupSteps(keyword: String?) -> [String] {
        let open = ["Tap Add Shortcut.", "Tap \u{2039} at the top left to go to Library.", "Tap Automation."]
        if let keyword, !sharedMessageKeywords.contains(keyword) {
            return open + ["Tap +, choose Message, enter \u{201C}\(keyword)\u{201D} in Message Contains, choose Run Immediately and tap Next.",
                           "Pick \u{201C}\(bankShortcutName)\u{201D}."]
        }
        return open + ["Turn on \u{201C}When I Get a Message Containing\u{201D} for your currency."]
    }

    /// Whose banks to show: the person's choice, else the phone's country if we know its banks, else the
    /// country of their currency. The bank page and Help both use it, so their steps agree.
    static func bankRegion(chosen: String?, phone: String?, currency: String) -> String {
        if let chosen { return chosen }
        let phone = phone ?? ""
        if !BankSenders.banks(region: phone).isEmpty { return phone }
        let byCurrency = ["AED": "AE", "SAR": "SA", "INR": "IN", "QAR": "QA", "KWD": "KW", "OMR": "OM", "BHD": "BH"]
        return byCurrency[currency] ?? phone
    }

    /// The word bank messages in that country contain, or nil when the country isn't known
    static func bankKeyword(region: String) -> String? {
        let keyword = BankSenders.keyword(region: region)
        return keyword == "Card" ? nil : keyword
    }

    /// A topic with the steps for this person's currency, where they differ from the general ones
    static func personalised(_ topic: GuideTopic, bankKeyword: String?) -> GuideTopic {
        guard topic.id == "bankMessages" else { return topic }
        let general = bankSetupSteps(keyword: nil), mine = bankSetupSteps(keyword: bankKeyword)
        guard let start = topic.steps.firstIndex(of: general[0]) else { return topic }
        var steps = topic.steps
        steps.replaceSubrange(start..<start + general.count, with: mine)
        return GuideTopic(id: topic.id, title: topic.title, symbol: topic.symbol, steps: steps, tip: topic.tip,
                          action: topic.action, actionTitle: topic.actionTitle, keywords: topic.keywords)
    }

    /// Best topics for what the person typed, most relevant first
    static func match(_ text: String) -> [GuideTopic] {
        let lower = text.lowercased()
        let scored = topics.map { topic in
            (topic, topic.keywords.reduce(0) { $0 + (lower.contains($1) ? ($1.contains(" ") ? 3 : 2) : 0) }
                + (lower.contains(topic.title.lowercased()) ? 4 : 0)
                + (topic.id == "addLoan" && addsALoan(lower) ? 6 : 0)
                + (topic.id == "automationOff" && notWorking(lower) && !aboutAStatement(lower) ? 6 : 0)
                + (topic.id == "importTrouble" && aboutAStatement(lower) && (notWorking(lower) || failing(lower)) ? 6 : 0))
        }
        return scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// "How do I add my car loan" is about adding one, "I paid my car loan" about paying it
    private static func addsALoan(_ lower: String) -> Bool {
        ["loan", "card", "mortgage", "debt"].contains(where: lower.contains)
            && ["add", "new", "took", "got a", "have a", "set up", "setup", "enter", "where"].contains(where: lower.contains)
            && !["pay", "paid", "instal"].contains(where: lower.contains)
    }

    /// "My Apple Pay automation isn't working" is about fixing it, not setting it up
    private static func notWorking(_ lower: String) -> Bool {
        ["not working", "isn't working", "isnt working", "doesn't work", "doesnt work", "not saving", "not saved",
         "nothing saved", "stopped", "disabled", "turned off", "not showing", "isn't showing"].contains(where: lower.contains)
    }

    /// About a bank statement file rather than the automatic capture
    private static func aboutAStatement(_ lower: String) -> Bool {
        ["statement", "pdf", "csv", "bank file"].contains(where: lower.contains)
    }

    /// "My statement won't import", "can't read my PDF"
    private static func failing(_ lower: String) -> Bool {
        ["won't", "wont", "can't", "cant", "error", "failed", "fails", "problem", "wrong", "locked", "password"].contains(where: lower.contains)
    }

    /// Every topic as plain text, for the on-device model
    static var reference: String {
        topics.map { t in
            "\(t.title):\n" + t.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                + (t.tip.map { "\nTip: \($0)" } ?? "")
        }.joined(separator: "\n\n")
    }
}
