import Foundation
import Testing
@testable import NokaelCore

struct ReceivedBudgetTests {
    func budget(_ from: String, _ month: String, _ amount: Decimal) -> ReceivedBudget {
        ReceivedBudget(link: BudgetLink(from: from, currency: "KES", month: month, lines: [.init(name: "Food", amount: amount)]),
                       receivedAt: Date(timeIntervalSince1970: 0))
    }

    @Test func aNewerBudgetFromTheSamePersonAndMonthReplacesTheOld() {
        var list = ReceivedBudget.keeping(budget("Wanjiru", "2026-12", 100), in: [])
        let firstId = list[0].id
        list = ReceivedBudget.keeping(budget("Amani", "2026-12", 50), in: list)
        list = ReceivedBudget.keeping(budget(" wanjiru ", "2026-12", 300), in: list)
        #expect(list.count == 2)
        let wanjiru = list.first { $0.title.lowercased().contains("wanjiru") }
        #expect(wanjiru?.total == 300 && wanjiru?.id == firstId)
        // Another month is kept as well, newest month first
        list = ReceivedBudget.keeping(budget("Wanjiru", "2027-01", 80), in: list)
        #expect(list.count == 3 && list.first?.month == "2027-01")
    }

    @Test func noNameShowsAsSomeone() {
        #expect(budget("", "2026-12", 1).title == "Someone")
    }

    @Test func theFileKeepsThemAndMemoryWorksWithoutOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = ReceivedBudgetFile(url: folder.appendingPathComponent("received.json"))
        #expect(file.load().isEmpty)
        let list = [budget("Ana", "2026-12", 10)]
        try file.save(list)
        #expect(ReceivedBudgetFile(url: file.url).load() == list)
        let memory = ReceivedBudgetFile(url: nil)
        try memory.save(list)
        #expect(memory.load() == list)
    }

    @Test func whereItWasAddedIsKeptAndAnOlderFileStillReads() throws {
        var added = budget("Ana", "2026-12", 10)
        added.addedTo = "2026-12"
        let data = try JSONEncoder().encode([added])
        #expect(try JSONDecoder().decode([ReceivedBudget].self, from: data).first?.addedTo == "2026-12")
        // Saved before addedTo existed
        let old = #"[{"id":"\#(UUID().uuidString)","from":"Ana","currency":"KES","month":"2026-12","lines":[{"name":"Food","amount":10}],"receivedAt":0}]"#
        #expect(try JSONDecoder().decode([ReceivedBudget].self, from: Data(old.utf8)).first?.addedTo == nil)
        // A newer share that wasn't added replaces it as just kept
        let list = ReceivedBudget.keeping(budget("Ana", "2026-12", 20), in: [added])
        #expect(list.count == 1 && list[0].addedTo == nil && list[0].total == 20)
    }
}
