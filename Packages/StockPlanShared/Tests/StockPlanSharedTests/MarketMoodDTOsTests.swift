import Foundation
import StockPlanShared
import Testing

@Suite("MarketMoodDTOs")
struct MarketMoodDTOsTests {
    private func decode(_ json: String) throws -> MarketMoodResponse {
        try JSONDecoder.stockPlanShared.decode(MarketMoodResponse.self, from: Data(json.utf8))
    }

    @Test("a full answer decodes, history ignored")
    func ready() throws {
        let mood = try decode(#"""
        {"status":"ready","score":62,"band":"greed","source":"norviq","asOf":"2026-12-24","comparisons":[{"period":"previous_close","score":54,"band":"neutral","asOf":"2026-12-23"},{"period":"week","score":21,"band":"extreme_fear","asOf":"2026-12-17"}],"inputs":[{"key":"trend","score":12,"value":0.01}],"history":[{"date":"2026-12-24","score":62}]}
        """#)
        #expect(mood.score == 62)
        #expect(mood.band == .greed)
        #expect(mood.asOf == "2026-12-24")
        #expect(mood.comparisons?.last == MarketMoodComparison(period: "week", score: 21, band: .extremeFear))
        #expect(mood.inputs == [MarketMoodInput(key: "trend", score: 12)])
    }

    @Test("pending carries only a status")
    func pending() throws {
        #expect(try decode(#"{"status":"pending"}"#) == MarketMoodResponse(status: "pending"))
    }

    @Test("a band this version does not know still decodes")
    func unknownBand() throws {
        #expect(try decode(#"{"status":"ready","score":90,"band":"euphoria"}"#).band == .unknown)
    }
}
