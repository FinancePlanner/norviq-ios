import Foundation
import StockPlanShared
import Testing

@Suite("CadenceShareDTOs")
struct CadenceShareDTOsTests {
    /// The shape of `GET /v1/cadence/share` (made-up figures).
    private static let set = #"""
    {"items":[{"symbol":"NFLX","name":null,"zone":"x3","asOf":"2026-12-29","lines":[{"kind":"title","text":"$NFLX","private":false},{"kind":"amount","text":"Amount invested: $1,500.00","private":true}]}],"skipped":[{"symbol":"NEWCO","reason":"pending"}]}
    """#

    @Test func decodesTheServersAnswer() throws {
        let set = try JSONDecoder.stockPlanShared.decode(CadenceShareSetDTO.self, from: Data(Self.set.utf8))
        #expect(set.items.first?.name == nil)
        #expect(set.items.first?.asOf == "2026-12-29")
        #expect(set.items.first?.lines.map(\.isPrivate) == [false, true])
        #expect(set.skipped == [CadenceShareSkippedDTO(symbol: "NEWCO", reason: "pending")])
    }
}
