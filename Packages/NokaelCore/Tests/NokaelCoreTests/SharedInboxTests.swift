import Foundation
import Testing
@testable import NokaelCore

struct SharedInboxTests {
    func inbox() -> (SharedInbox, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (SharedInbox(url: folder.appendingPathComponent("shared.json")), folder)
    }

    @Test func messagesWaitInOrderAndAreTakenOnce() throws {
        let (box, folder) = inbox()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = Date(timeIntervalSince1970: 1_000)
        #expect(box.add("  Spent USD 12.50 at Corner Shop  \n", at: first))
        #expect(box.add("Salary of USD 2,000.00 received", at: first.addingTimeInterval(60)))
        #expect(!box.add("   \n "))
        let taken = box.take()
        #expect(taken.map(\.text) == ["Spent USD 12.50 at Corner Shop", "Salary of USD 2,000.00 received"])
        #expect(taken.first?.sharedAt == first)
        #expect(box.take().isEmpty)
    }

    @Test func theListStaysSmall() throws {
        let (box, folder) = inbox()
        defer { try? FileManager.default.removeItem(at: folder) }
        for n in 0..<(SharedInbox.most + 5) { box.add("Message \(n)") }
        let items = box.items()
        #expect(items.count == SharedInbox.most && items.first?.text == "Message 5")
        box.add(String(repeating: "x", count: SharedInbox.longest + 100))
        #expect(box.items().last?.text.count == SharedInbox.longest)
    }

    @Test func noPlaceToKeepThemMeansNothingIsAdded() {
        let box = SharedInbox(url: nil)
        #expect(!box.add("Spent EUR 4.00 at Bakery"))
        #expect(box.take().isEmpty)
    }
}
