import Foundation
import Testing
@testable import NokaelCore

struct OweLinkTests {
    @Test func aLinkReadsBackTheSame() throws {
        let due = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let link = OweLink(amount: Decimal(string: "1250.5")!, currency: "EUR", name: "Zoë & Sam", payBackBy: due)
        #expect(link.url.absoluteString.hasPrefix("https://money.nokael.com/owe#v=1&a=1250.5&c=EUR&n=Zo"))
        let read = try #require(OweLink(url: link.url))
        #expect(read == link)
        #expect(OweLink(url: link.appURL) == link)
    }

    @Test func theDetailsStayAfterTheHashSoTheWebsiteNeverSeesThem() {
        let link = OweLink(amount: 40, currency: "USD", name: "Ana")
        #expect(link.url.query() == nil && link.url.path() == "/owe")
        #expect(link.url.fragment()?.contains("Ana") == true)
    }

    @Test func noNameAndNoDateAreFine() throws {
        let read = try #require(OweLink(url: URL(string: "https://money.nokael.com/owe#v=1&a=75&c=jpy")!))
        #expect(read.amount == 75 && read.currency == "JPY" && read.name.isEmpty && read.payBackBy == nil)
    }

    @Test func badLinksAreRefused() {
        for text in ["https://money.nokael.com/owe#v=1&a=-5&c=USD", "https://money.nokael.com/owe#v=1&a=0&c=USD",
                     "https://money.nokael.com/owe#v=1&a=10&c=DOLLARS", "https://money.nokael.com/owe#v=2&a=10&c=USD",
                     "https://example.com/owe#v=1&a=10&c=USD", "https://money.nokael.com/friend#v=1&a=10&c=USD",
                     "https://money.nokael.com/owe", "nokaelmoney://bills"] {
            #expect(OweLink(url: URL(string: text)!) == nil, "\(text)")
        }
    }

    @Test func aLongNameIsCut() throws {
        let long = String(repeating: "A", count: 200)
        let read = try #require(OweLink(url: OweLink(amount: 1, currency: "GBP", name: long).url))
        #expect(read.name.count == 60)
    }

    @Test func theTotalIsBroughtUpToDate() {
        #expect(OweLink.change(owedNow: 0, linkSays: 300) == .add(300))
        #expect(OweLink.change(owedNow: 100, linkSays: 300) == .add(200))
        #expect(OweLink.change(owedNow: 300, linkSays: 200) == .lower(100))
        #expect(OweLink.change(owedNow: 300, linkSays: 300) == .same)
        // They owe you, not the other way: the link adds its whole amount
        #expect(OweLink.change(owedNow: -50, linkSays: 20) == .add(20))
    }
}
