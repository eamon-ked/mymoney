import Foundation
import Testing
@testable import NokaelCore

struct BudgetLinkTests {
    let link = BudgetLink(from: "Ana", currency: "EUR", month: "2026-12", lines: [
        .init(name: "Groceries", amount: 450), .init(name: "Eating out & cafés", amount: Decimal(string: "120.5")!),
        .init(name: "Rent*Flat", amount: 1200)])

    @Test func aBudgetReadsBackTheSame() throws {
        #expect(link.url.absoluteString.hasPrefix("https://money.nokael.com/budget#v=1&c=EUR&m=2026-12&n=Ana&b=Groceries*450"))
        #expect(BudgetLink(url: link.url) == link)
        #expect(BudgetLink(url: link.appURL) == link)
        #expect(link.url.query() == nil)
        #expect(link.total == Decimal(string: "1770.5")!)
    }

    @Test func badLinksAreRefused() {
        for text in ["https://money.nokael.com/budget#v=1&c=EUR&m=2026-12",            // no lines
                     "https://money.nokael.com/budget#v=1&c=EUR&m=2026-13&b=Food*5",    // no such month
                     "https://money.nokael.com/budget#v=1&c=EURO&m=2026-12&b=Food*5",
                     "https://money.nokael.com/owe#v=1&c=EUR&m=2026-12&b=Food*5"] {
            #expect(BudgetLink(url: URL(string: text)!) == nil, "\(text)")
        }
        // A broken line is skipped, the rest kept
        let read = BudgetLink(url: URL(string: "https://money.nokael.com/budget#v=1&c=usd&m=2026-01&b=Food*-5&b=Bus*30&b=*9")!)
        #expect(read?.lines == [.init(name: "Bus", amount: 30)] && read?.currency == "USD")
    }

    @Test func linesMatchYourCategoriesByName() {
        let groceries = UUID(), cafes = UUID()
        let found = link.matches(to: [(groceries, " groceries", 300), (cafes, "Eating Out & Cafes", 0)])
        #expect(found.map(\.categoryId) == [groceries, cafes, nil])
        #expect(found[0].plannedNow == 300 && found[2].isNew)
    }

    @Test func theSameNameTwiceKeepsTheLaterOne() {
        let twice = BudgetLink(from: "", currency: "GBP", month: "2027-02", lines: [.init(name: "Food", amount: 10), .init(name: "food", amount: 20)])
        #expect(twice.matches(to: []).map(\.line.amount) == [20])
    }
}
