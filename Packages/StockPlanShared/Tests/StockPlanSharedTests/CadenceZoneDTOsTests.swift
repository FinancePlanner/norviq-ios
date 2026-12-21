import Foundation
import StockPlanShared
import Testing

/// Fixtures are real response bodies from the backend route tests
/// (synthetic numbers, no production data).
@Suite("CadenceZoneDTOs")
struct CadenceZoneDTOsTests {
    private static let detail = #"""
    {"symbol":"AAPL","status":"ready","timeframes":{"M":{"locked":false,"confirmed":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-10-31","asOf":"2026-10-30","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08},"forming":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-11-30","asOf":"2026-11-29","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08},"history":[{"periodEnd":"2026-10-31","close":300,"trend":280,"zone":"x3","touchZone":null,"basis":"valuation"},{"periodEnd":"2026-11-30","close":300,"trend":280,"zone":"x3","touchZone":null,"basis":"valuation"}],"valuation":{"asOf":"2026-11-16","disagree":true,"multiples":[{"metric":"pe","status":"valid","value":22.9,"median":33.7,"percentile":0.12,"quarterEnd":"2026-06-30"},{"metric":"pfcf","status":"undefined","value":null,"median":25,"percentile":1,"quarterEnd":"2026-06-30"}],"priceLevels":{"x4":null,"x3":310.5,"x2":355.2,"extended":612,"veryExtended":640.75}}},"Q":{"locked":true},"W":{"locked":true},"Y":{"locked":true}},"rules":{"version":2,"x4":0.03,"x3":0.1,"x2":0.25,"extended":0.9,"veryExtended":0.97,"lens":"valuation"}}
    """#

    private static let list = #"""
    [{"symbol":"AAPL","status":"ready","confirmed":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-10-31","asOf":"2026-10-30","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08},"forming":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-11-30","asOf":"2026-11-29","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08}}]
    """#

    private static let pending = #"""
    {"symbol":"ZZZZ","status":"pending","timeframes":{"M":{"locked":false,"confirmed":null,"forming":null,"history":[],"valuation":null},"Q":{"locked":true},"W":{"locked":true},"Y":{"locked":true}},"rules":{"version":2,"x4":0.03,"x3":0.1,"x2":0.25,"extended":0.9,"veryExtended":0.97,"lens":"valuation"}}
    """#

    private static let listWithUnknownZone = #"""
    [{"symbol":"AAPL","status":"ready","confirmed":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-10-31","asOf":"2026-10-30","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08},"forming":{"zone":"x5","cappedZone":"very_extended","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-11-30","asOf":"2026-11-29","close":300,"trend":280,"distance":0.07,"percentile":0.08,"sampleCount":110,"touchZone":null,"ruleVersion":2,"basis":"valuation","trendZone":"steady","trendPercentile":0.6,"valuationZone":"x3","valuationPercentile":0.08}}]
    """#

    /// Rule version 3: a short-history reading, and timeframe price levels.
    private static let shortHistory = #"""
    {"symbol":"RKLB","status":"ready","timeframes":{"M":{"locked":false,"confirmed":null,"forming":{"zone":"x3","cappedZone":"x3","multiplier":3,"guardReason":null,"guardChecked":false,"periodEnd":"2026-12-31","asOf":"2026-12-18","close":20,"trend":24,"distance":-0.16,"percentile":0.08,"sampleCount":40,"touchZone":null,"ruleVersion":3,"basis":"trend","trendZone":"x3","trendPercentile":0.08,"valuationZone":null,"valuationPercentile":null,"shortHistory":true,"historyMonths":54},"history":[],"valuation":null,"priceLevels":{"x4":null,"x3":21.5,"x2":23.75,"extended":31,"veryExtended":null}},"Q":{"locked":true},"W":{"locked":true},"Y":{"locked":true}},"rules":{"version":3,"x4":0.03,"x3":0.1,"x2":0.25,"extended":0.9,"veryExtended":0.97,"lens":"trend"}}
    """#

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.stockPlanShared.decode(type, from: Data(json.utf8))
    }

    @Test("detail decodes the monthly valuation, history and rules")
    func detailDecodes() throws {
        let d = try decode(CadenceStockDetailDTO.self, Self.detail)
        #expect(d.symbol == "AAPL")
        #expect(d.status == "ready")
        let m = try #require(d.timeframes["M"])
        #expect(m.locked == false)
        let forming = try #require(m.forming)
        #expect(forming.zone == .x3)
        #expect(forming.cappedZone == .x3)
        #expect(forming.multiplier == 3)
        #expect(forming.basis == "valuation")
        #expect(forming.trendZone == .steady)
        #expect(forming.valuationPercentile == 0.08)
        #expect(forming.guardReason == nil)
        #expect(forming.guardChecked == false)
        #expect(forming.periodEnd == "2026-11-30")
        #expect(m.confirmed?.periodEnd == "2026-10-31")
        #expect(m.history?.count == 2)
        #expect(m.history?.first?.zone == .x3)
        let v = try #require(m.valuation)
        #expect(v.disagree == true)
        #expect(v.multiples.count == 2)
        #expect(v.multiples[0].metric == "pe")
        #expect(v.multiples[0].value == 22.9)
        #expect(v.multiples[1].status == "undefined")
        #expect(v.multiples[1].value == nil)
        #expect(v.multiples[1].percentile == 1)
        #expect(v.priceLevels.x4 == nil)
        #expect(v.priceLevels.x3 == 310.5)
        #expect(v.priceLevels.veryExtended == 640.75)
        #expect(d.rules.lens == "valuation")
        #expect(d.rules.x4 == 0.03)
        #expect(d.rules.veryExtended == 0.97)
    }

    @Test("a locked timeframe decodes with only locked set")
    func lockedTimeframe() throws {
        let d = try decode(CadenceStockDetailDTO.self, Self.detail)
        let w = try #require(d.timeframes["W"])
        #expect(w.locked)
        #expect(w.confirmed == nil)
        #expect(w.forming == nil)
        #expect(w.history == nil)
        #expect(w.valuation == nil)
    }

    @Test("a symbol not covered yet is pending with empty history")
    func pendingDecodes() throws {
        let d = try decode(CadenceStockDetailDTO.self, Self.pending)
        #expect(d.status == "pending")
        let m = try #require(d.timeframes["M"])
        #expect(m.forming == nil)
        #expect(m.confirmed == nil)
        #expect(m.history?.isEmpty == true)
        #expect(m.valuation == nil)
    }

    @Test("list items decode")
    func listDecodes() throws {
        let items = try decode([CadenceListItemDTO].self, Self.list)
        #expect(items.count == 1)
        #expect(items[0].symbol == "AAPL")
        #expect(items[0].confirmed?.zone == .x3)
        #expect(items[0].forming?.asOf == "2026-11-29")
    }

    @Test("an unknown zone decodes as unknown, so a newer server never breaks an older client")
    func unknownZone() throws {
        let items = try decode([CadenceListItemDTO].self, Self.listWithUnknownZone)
        #expect(items[0].forming?.zone == .unknown)
        #expect(items[0].forming?.cappedZone == .veryExtended)
    }

    @Test("rule version 3 fields decode: short history, history months, timeframe price levels")
    func shortHistoryDecodes() throws {
        let d = try decode(CadenceStockDetailDTO.self, Self.shortHistory)
        let m = try #require(d.timeframes["M"])
        let forming = try #require(m.forming)
        #expect(forming.isShortHistory)
        #expect(forming.historyMonths == 54)
        let levels = try #require(m.priceLevels)
        #expect(levels.x4 == nil)
        #expect(levels.x3 == 21.5)
        #expect(levels.extended == 31)
        #expect(levels.veryExtended == nil)
    }

    @Test("an older server without the version 3 fields still decodes")
    func versionTwoHasNoShortHistory() throws {
        let d = try decode(CadenceStockDetailDTO.self, Self.detail)
        let m = try #require(d.timeframes["M"])
        #expect(m.priceLevels == nil)
        #expect(m.forming?.shortHistory == nil)
        #expect(m.forming?.isShortHistory == false)
        #expect(m.forming?.historyMonths == nil)
    }

    @Test("zone raw values match the wire")
    func rawValues() {
        #expect(CadenceZoneKind.veryExtended.rawValue == "very_extended")
        #expect(CadenceZoneKind(rawValue: "x4") == .x4)
    }
}
