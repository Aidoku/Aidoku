import Foundation
import Testing
@testable import Aidoku

@Suite struct KomgaSearchTests {
    @Test func escapesTitleOnceOnTheWire() throws {
        let body = KomgaSearchBody(condition: .deleted(false), fullTextSearch: #"[Group (Artist)] A&B: Why? \ /"#)
        let fallback = try #require(body.literalTitleFallback)
        let data = try JSONEncoder().encode(fallback)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["fullTextSearch"] as? String == #"\[Group \(Artist\)\] A\&B\: Why\? \\ \/"#)
        #expect(json["condition"] != nil)
    }

    @Test(arguments: [nil, "", "終将成为你", "two words"] as [String?])
    func skipsRedundantRequests(query: String?) {
        #expect(KomgaSearchBody(fullTextSearch: query).literalTitleFallback == nil)
    }
}
