import Foundation
import StockPlanShared
import Testing

/// The list fixture is a real response body from the backend tests
/// (synthetic numbers, no production data).
@Suite("DipDTOs")
struct DipDTOsTests {
    private static let list = #"""
    {"asOf":"2026-12-18","items":[{"symbol":"AAPL","stockId":"91A4EAD9-7CAA-4BD3-B0C3-FECBB5435A31","name":"Apple Inc","status":"ready","asOf":"2026-12-18","close":110,"currency":"USD","sessions":260,"distances":{"sma200":-0.050664319218437726,"sma100":-0.08933612603588015,"sma50":-0.10664977422603383,"sma10":-0.11190053285968005,"high52w":null,"d1":-0.12559618441971376,"w1":-0.1228070175438597,"m1":-0.11075181891673402,"m3":-0.07872696817420444,"m6":-0.024822695035460973,"y1":null},"trend":[113.6,113.9,114.2,110],"cadenceZone":"x2"},{"symbol":"NEWCO","stockId":"216F09DD-1E7B-4A1E-9CCE-0F05BD7132CA","status":"waiting","sessions":0,"distances":{"sma200":null,"sma100":null,"sma50":null,"sma10":null,"high52w":null,"d1":null,"w1":null,"m1":null,"m3":null,"m6":null,"y1":null},"trend":[]}]}
    """#

    /// Only the required keys, with a status and a zone this build does not know.
    private static let newerServer = #"""
    {"asOf":null,"items":[{"symbol":"ZZZZ","status":"halted","sessions":3,"distances":{"sma200":null,"sma100":null,"sma50":null,"sma10":null,"high52w":null,"d1":null,"w1":null,"m1":null,"m3":null,"m6":null,"y1":null},"trend":[],"cadenceZone":"x5"}]}
    """#

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.stockPlanShared.decode(type, from: Data(json.utf8))
    }

    @Test("a ready item decodes every field")
    func readyItem() throws {
        let list = try decode(DipListDTO.self, Self.list)
        #expect(list.asOf == "2026-12-18")
        #expect(list.items.count == 2)
        let item = try #require(list.items.first)
        #expect(item.symbol == "AAPL")
        #expect(item.stockId == "91A4EAD9-7CAA-4BD3-B0C3-FECBB5435A31")
        #expect(item.name == "Apple Inc")
        #expect(item.status == .ready)
        #expect(item.asOf == "2026-12-18")
        #expect(item.close == 110)
        #expect(item.currency == "USD")
        #expect(item.sessions == 260)
        #expect(item.distances.sma200 == -0.050664319218437726)
        #expect(item.distances.high52w == nil)
        #expect(item.distances.y1 == nil)
        #expect(item.trend == [113.6, 113.9, 114.2, 110])
        #expect(item.cadenceZone == .x2)
    }

    @Test("a waiting item decodes without the optional keys")
    func waitingItem() throws {
        let item = try #require(try decode(DipListDTO.self, Self.list).items.last)
        #expect(item.symbol == "NEWCO")
        #expect(item.status == .waiting)
        #expect(item.sessions == 0)
        #expect(item.name == nil)
        #expect(item.asOf == nil)
        #expect(item.close == nil)
        #expect(item.currency == nil)
        #expect(item.cadenceZone == nil)
        #expect(item.trend.isEmpty)
        #expect(item.distances.sma200 == nil)
    }

    @Test("each status decodes to its own case")
    func knownStatuses() throws {
        #expect(try decode([DipStatus].self, #"["ready","stale","waiting"]"#) == [.ready, .stale, .waiting])
    }

    @Test("each distance keeps its wire key, digits and all")
    func distanceKeys() throws {
        let d = try decode(DipDistancesDTO.self, #"""
        {"sma200":1,"sma100":2,"sma50":3,"sma10":4,"high52w":5,"d1":6,"w1":7,"m1":8,"m3":9,"m6":10,"y1":11}
        """#)
        #expect(
            [d.sma200, d.sma100, d.sma50, d.sma10, d.high52w, d.d1, d.w1, d.m1, d.m3, d.m6, d.y1]
                == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        )
    }

    @Test("an unknown status and zone decode as unknown, so a newer server never breaks an older client")
    func unknownStatusAndZone() throws {
        let item = try #require(try decode(DipListDTO.self, Self.newerServer).items.first)
        #expect(item.status == .unknown)
        #expect(item.cadenceZone == .unknown)
        #expect(item.stockId == nil)
    }

    @Test("no holdings is an empty list without a date")
    func emptyList() throws {
        let list = try decode(DipListDTO.self, #"{"asOf":null,"items":[]}"#)
        #expect(list.asOf == nil)
        #expect(list.items.isEmpty)
    }
}
