import Foundation
import Testing
@testable import StockPlanShared

struct MarketBriefDTOsTests {
    @Test
    func `slot and enum raw values match the wire format`() {
        #expect(MarketBriefSlot.allCases.map(\.rawValue) == ["morning", "evening"])
        #expect(MarketBriefDirection.down.rawValue == "down")
        #expect(MarketBriefItemKind.earnings.rawValue == "earnings")
    }

    @Test
    func `response round-trips through JSON with camelCase keys`() throws {
        let response = MarketBriefResponse(
            enabled: true,
            tradingDate: "2026-10-08",
            slot: .morning,
            language: "pt-PT",
            greeting: "Bom dia,",
            groups: [
                MarketBriefQuoteGroup(
                    id: "eu_open",
                    title: "Abertura europeia negativa",
                    tone: .down,
                    rows: [MarketBriefQuoteRow(
                        symbol: "^GDAXI",
                        flag: "🇩🇪",
                        name: "DAX",
                        level: "25.032",
                        changePercent: "0,77%",
                        direction: .down
                    )]
                ),
            ],
            items: [MarketBriefItem(kind: .highlight, text: "O tom é risk-off.", tickers: [], sourceUrl: nil)],
            generatedAt: "2026-10-08T07:15:00Z",
            degraded: false
        )
        let data = try JSONEncoder().encode(response)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"tradingDate\""))
        #expect(json.contains("\"changePercent\""))
        #expect(try JSONDecoder().decode(MarketBriefResponse.self, from: data) == response)
    }

    @Test
    func `empty response carries no brief`() {
        let empty = MarketBriefResponse.empty(language: "en", enabled: false)
        #expect(empty.enabled == false)
        #expect(empty.tradingDate == nil)
        #expect(empty.slot == nil)
        #expect(empty.groups.isEmpty)
        #expect(empty.items.isEmpty)
        #expect(empty.degraded == false)
    }

    @Test
    func `unknown item kinds are dropped and unknown directions render flat`() throws {
        let json = """
        {"enabled":true,"tradingDate":"2026-10-15","slot":"evening","language":"en",
         "greeting":"Good evening,","generatedAt":"2026-10-15T21:30:00Z","degraded":false,
         "groups":[{"id":"us_close","title":"US close","tone":"sideways","rows":[
           {"symbol":"^GSPC","flag":"🇺🇸","name":"S&P 500","level":"6,812",
            "changePercent":"0.4%","direction":"sideways"}]}],
         "items":[{"kind":"story","text":"Kept.","tickers":["AAPL"]},
                  {"kind":"poll","text":"Dropped.","tickers":[]}]}
        """
        let decoded = try JSONDecoder().decode(MarketBriefResponse.self, from: Data(json.utf8))
        #expect(decoded.items.map(\.text) == ["Kept."])
        #expect(decoded.groups.first?.tone == .flat)
        #expect(decoded.groups.first?.rows.first?.direction == .flat)
        #expect(decoded.previous == nil)
    }

    @Test
    func `previous reference round-trips`() throws {
        let response = MarketBriefResponse(
            enabled: true,
            tradingDate: "2026-10-15",
            slot: .morning,
            language: "en",
            greeting: nil,
            groups: [],
            items: [],
            generatedAt: "2026-10-15T07:15:00Z",
            degraded: false,
            previous: MarketBriefRef(slot: .evening, tradingDate: "2026-10-14")
        )
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(MarketBriefResponse.self, from: data)
        #expect(decoded.previous == MarketBriefRef(slot: .evening, tradingDate: "2026-10-14"))
    }

    @Test
    func `notification preferences round-trip`() throws {
        let prefs = MarketBriefNotificationPreferences(enabled: true, language: "pt-PT")
        let data = try JSONEncoder().encode(prefs)
        #expect(try JSONDecoder().decode(MarketBriefNotificationPreferences.self, from: data) == prefs)
    }

    // MARK: - Narrative (S6, sent only with include=edition)

    private func decodeBrief(_ json: String) throws -> MarketBriefResponse {
        try JSONDecoder().decode(MarketBriefResponse.self, from: Data(json.utf8))
    }

    private let briefPrefix = #"{"enabled":true,"language":"en","groups":[],"items":[],"degraded":false"#

    @Test
    func `narrative decodes regime read watch and items`() throws {
        let response = try decodeBrief(briefPrefix + #"""
        ,"narrative":{"regime":"Risk-off: yields up, tech down.","read":"One paragraph.",
          "watch":["If the 10-year holds above 4.2%, pressure on tech persists."],
          "items":[{"kind":"story","category":"rates_macro","headline":"Yields climb",
            "summary":"The 10-year rose 6 bp.","whyItMatters":"Higher yields weigh on growth stocks.",
            "tickers":[],"sourceUrl":"https://www.reuters.com/x"}]}}
        """#)
        let narrative = try #require(response.narrative)
        #expect(narrative.regime == "Risk-off: yields up, tech down.")
        #expect(narrative.read == "One paragraph.")
        #expect(narrative.watch.count == 1)
        #expect(narrative.items.count == 1)
        #expect(narrative.items[0].kind == .story)
        #expect(narrative.items[0].category == .ratesMacro)
        #expect(narrative.items[0].headline == "Yields climb")
        #expect(narrative.items[0].whyItMatters == "Higher yields weigh on growth stocks.")
        #expect(narrative.items[0].sourceUrl == "https://www.reuters.com/x")
    }

    @Test
    func `malformed narrative leaves the brief intact`() throws {
        let response = try decodeBrief(briefPrefix + #","narrative":"oops"}"#)
        #expect(response.narrative == nil)
        #expect(response.enabled)
        #expect(response.language == "en")
    }

    @Test
    func `narrative tolerates bad watch, unknown kinds and categories`() throws {
        let response = try decodeBrief(briefPrefix + #"""
        ,"narrative":{"watch":"text","items":[
          {"kind":"chart","headline":"x","summary":"y","tickers":[]},
          {"kind":"highlight","category":"crypto","headline":"Bitcoin slips","summary":"BTC fell 2%.","tickers":["BTC"]}]}}
        """#)
        let narrative = try #require(response.narrative)
        #expect(narrative.watch == [])
        #expect(narrative.items.count == 1)
        #expect(narrative.items[0].headline == "Bitcoin slips")
        #expect(narrative.items[0].category == nil)

        let noItems = try decodeBrief(briefPrefix + #","narrative":{"regime":"Calm."}}"#)
        #expect(noItems.narrative?.items == [])
        #expect(noItems.narrative?.regime == "Calm.")
    }

    @Test
    func `nulls decode as nil`() throws {
        let response = try decodeBrief(briefPrefix + #"""
        ,"narrative":{"regime":null,"read":null,"watch":[],"items":[{"kind":"story","category":"policy",
          "headline":"h","summary":"s","whyItMatters":null,"tickers":[],"sourceUrl":null}]}}
        """#)
        let narrative = try #require(response.narrative)
        #expect(narrative.regime == nil)
        #expect(narrative.read == nil)
        #expect(narrative.items[0].whyItMatters == nil)
        #expect(narrative.items[0].sourceUrl == nil)
        #expect(narrative.items[0].category == .policy)
    }

    @Test
    func `response without narrative round-trips without the key`() throws {
        let response = MarketBriefResponse(
            enabled: true,
            tradingDate: "2026-12-03",
            slot: .evening,
            language: "en",
            greeting: nil,
            groups: [],
            items: [],
            generatedAt: "2026-12-03T21:30:00Z",
            degraded: false
        )
        let data = try JSONEncoder().encode(response)
        #expect(!String(decoding: data, as: UTF8.self).contains("narrative"))
        let decoded = try JSONDecoder().decode(MarketBriefResponse.self, from: data)
        #expect(decoded == response)
        #expect(decoded.narrative == nil)
    }

    // MARK: edition movers

    private let moversJSON = #"""
    ,"edition":{"schemaVersion":2,"id":"MI-2026-12-03-C","kind":"close","movers":{
      "universe":"us_large_cap","asOf":"2026-12-03T21:00:00Z",
      "gainers":[{"symbol":"NVDA","name":"NVIDIA Corporation","price":182.5,"changePct":4.25,"catalystItem":0},
                 {"symbol":"AMD","name":"Advanced Micro Devices","price":140,"changePct":3.1}],
      "losers":[{"symbol":"TSLA","name":"Tesla","price":201.1,"changePct":-13.65,"catalystItem":2}]}}}
    """#

    @Test
    func `edition movers decode with a catalystItem of zero`() throws {
        let response = try decodeBrief(briefPrefix + moversJSON)
        let movers = try #require(response.edition?.movers)
        #expect(movers.universe == "us_large_cap")
        #expect(movers.asOf == "2026-12-03T21:00:00Z")
        #expect(movers.gainers.map(\.symbol) == ["NVDA", "AMD"])
        #expect(movers.gainers[0].catalystItem == 0)
        #expect(movers.gainers[0].price == 182.5)
        #expect(movers.losers[0].changePct == -13.65)
        #expect(movers.losers[0].catalystItem == 2)
    }

    @Test
    func `edition without movers decodes`() throws {
        let response = try decodeBrief(briefPrefix + #","edition":{"schemaVersion":2,"id":"MI-2026-12-03-O","kind":"open"}}"#)
        #expect(response.edition != nil)
        #expect(response.edition?.movers == nil)
    }

    @Test
    func `mover without catalystItem decodes as nil`() throws {
        let response = try decodeBrief(briefPrefix + moversJSON)
        #expect(response.edition?.movers?.gainers[1].catalystItem == nil)
    }

    @Test
    func `older brief without an edition still decodes`() throws {
        let response = try decodeBrief(briefPrefix + "}")
        #expect(response.edition == nil)
        #expect(response.narrative == nil)
    }

    @Test
    func `malformed movers leave the edition and brief intact`() throws {
        let response = try decodeBrief(briefPrefix + #","edition":{"id":"MI-2026-12-03-C","movers":{"universe":7}}}"#)
        #expect(response.edition != nil)
        #expect(response.edition?.movers == nil)
        let bad = try decodeBrief(briefPrefix + #","edition":"nope"}"#)
        #expect(bad.edition == nil)
    }

    @Test
    func `a malformed mover is dropped, the rest kept`() throws {
        let response = try decodeBrief(briefPrefix + #"""
        ,"edition":{"movers":{"universe":"us_large_cap","asOf":"2026-12-03T21:00:00Z",
          "gainers":[{"symbol":"X"},{"symbol":"NVDA","name":"n","price":1,"changePct":2}],"losers":"oops"}}}
        """#)
        let movers = try #require(response.edition?.movers)
        #expect(movers.gainers.map(\.symbol) == ["NVDA"])
        #expect(movers.losers == [])
    }
}
