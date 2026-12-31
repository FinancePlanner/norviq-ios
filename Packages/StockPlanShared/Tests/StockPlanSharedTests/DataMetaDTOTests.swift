import Foundation
import StockPlanShared
import Testing

@Suite("DataMetaDTO")
struct DataMetaDTOTests {
    private let full = DataMeta(
        source: "SEC filings (13F)", sourceUrl: "https://www.sec.gov/", asOf: "2026-09-30",
        updatedAt: "2026-12-30T01:00:00Z", cadence: .quarterly, stale: false, notice: "Filed late."
    )

    private func decode(_ json: String) throws -> DataMeta {
        try JSONDecoder.stockPlanShared.decode(DataMeta.self, from: Data(json.utf8))
    }

    private func minimal(cadence: String) -> String {
        """
        {"source":"US Treasury","asOf":"2026-12-28","updatedAt":"2026-12-29T01:00:00Z","cadence":"\(cadence)","stale":false}
        """
    }

    @Test("the full JSON decodes")
    func decodesFull() throws {
        let meta = try decode(#"""
        {"source":"SEC filings (13F)","sourceUrl":"https://www.sec.gov/","asOf":"2026-09-30","updatedAt":"2026-12-30T01:00:00Z","cadence":"quarterly","stale":false,"notice":"Filed late."}
        """#)
        #expect(meta == full)
    }

    @Test("a cadence this version does not know still decodes")
    func unknownCadence() throws {
        #expect(try decode(minimal(cadence: "weekly")).cadence == .unknown)
    }

    @Test("a missing sourceUrl and notice are nil")
    func optionalFields() throws {
        let meta = try decode(minimal(cadence: "daily"))
        #expect(meta.sourceUrl == nil)
        #expect(meta.notice == nil)
        #expect(meta.cadence == .daily)
    }

    private static let cadences = "intraday daily twice-monthly monthly quarterly static"
        .split(separator: " ")
        .map(String.init)

    @Test("every cadence the server sends round-trips", arguments: cadences)
    func roundTrips(raw: String) throws {
        let meta = try decode(minimal(cadence: raw))
        #expect(meta.cadence != .unknown)
        let encoded = try JSONEncoder().encode(meta.cadence)
        #expect(String(bytes: encoded, encoding: .utf8) == "\"\(raw)\"")
    }

    @Test("asStale changes stale and nothing else")
    func asStale() {
        #expect(full.asStale == DataMeta(
            source: full.source, sourceUrl: full.sourceUrl, asOf: full.asOf,
            updatedAt: full.updatedAt, cadence: full.cadence, stale: true, notice: full.notice
        ))
    }
}
