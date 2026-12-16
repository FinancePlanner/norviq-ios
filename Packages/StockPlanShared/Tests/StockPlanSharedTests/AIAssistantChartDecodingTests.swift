import Foundation
import StockPlanShared
import Testing

@Suite("Assistant chart DTOs")
struct AIAssistantChartDecodingTests {
    /// The backend's golden turn, byte for byte. The app's tests own the copy, so there is only one.
    private func goldenData() throws -> Data {
        let repository = (0 ..< 5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        return try Data(contentsOf: repository
            .appending(path: "financeplanTests/Fixtures/assistant_chart_turn.golden.json"))
    }

    /// The golden turn with its chart changed, as `message.chart` and as `chart`.
    private func turn(_ change: (inout [String: Any]) -> Void) throws -> AIAssistantTurnResponse {
        var turn = try #require(JSONSerialization.jsonObject(with: goldenData()) as? [String: Any])
        var message = try #require(turn["message"] as? [String: Any])
        var chart = try #require(turn["chart"] as? [String: Any])
        change(&chart)
        message["chart"] = chart
        turn["message"] = message
        turn["chart"] = chart
        return try JSONDecoder().decode(
            AIAssistantTurnResponse.self,
            from: JSONSerialization.data(withJSONObject: turn)
        )
    }

    /// The same with one panel changed. The last one, so that a check of only the first panel fails.
    private func turnChangingLastPanel(_ change: (inout [String: Any]) -> Void) throws -> AIAssistantTurnResponse {
        try turn { chart in
            var panels = chart["panels"] as? [[String: Any]] ?? []
            change(&panels[panels.count - 1])
            chart["panels"] = panels
        }
    }

    private func expectTextOnly(_ turn: AIAssistantTurnResponse, _ shape: String) {
        #expect(turn.chart == nil, "\(shape): turn.chart")
        #expect(turn.message.chart == nil, "\(shape): message.chart")
        #expect(turn.message.content.hasPrefix("Apple's revenue"), "\(shape): the text stays")
        #expect(turn.kind == .message)
    }

    @Test("A turn without a chart still decodes")
    func turnDecodesWithoutChart() throws {
        let json = """
        {"kind":"message","conversationId":"c1","message":{"id":"m1","conversationId":"c1","role":"assistant","content":"Hello","createdAt":"2026-09-22T15:00:00Z"}}
        """
        let turn = try JSONDecoder().decode(AIAssistantTurnResponse.self, from: Data(json.utf8))
        #expect(turn.chart == nil)
        #expect(turn.message.chart == nil)
        #expect(turn.message.content == "Hello")
        #expect(turn.pendingAction == nil && turn.memo == nil && turn.watchProposal == nil)
        let encoded = try #require(String(bytes: JSONEncoder().encode(turn), encoding: .utf8))
        #expect(!encoded.contains("chart"))
    }

    @Test("The other parts of a turn decode beside a chart, and still fail the turn when broken")
    func turnKeepsItsOtherParts() throws {
        var object = try #require(JSONSerialization.jsonObject(with: goldenData()) as? [String: Any])
        object["memo"] = ["id": "memo1", "symbol": "AAPL", "title": "T", "verdict": "V", "bookmarked": true]
        object["pendingAction"] = [
            "id": "a1", "toolName": "delete_expense", "summary": "S", "arguments": "{}",
            "status": "pending", "expiresAt": "2026-12-02T10:30:00Z", "createdAt": "2026-12-02T09:30:00Z",
        ]
        let turn = try JSONDecoder().decode(
            AIAssistantTurnResponse.self, from: JSONSerialization.data(withJSONObject: object)
        )
        #expect(turn.memo?.symbol == "AAPL")
        #expect(turn.pendingAction?.id == "a1")
        #expect(turn.chart != nil)

        object["memo"] = ["id": 1]
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AIAssistantTurnResponse.self, from: broken)
        }
    }

    @Test("The golden chart decodes on the message and on the turn", arguments: [JSONDecoder(), .stockPlanShared])
    func turnDecodesWithChart(decoder: JSONDecoder) throws {
        let turn = try decoder.decode(AIAssistantTurnResponse.self, from: goldenData())
        let chart = try #require(turn.message.chart)
        #expect(turn.chart == chart)
        #expect(chart.version == 1)
        #expect(chart.id == "7c1f5f0e-2d0b-4a56-9a0e-5f3b1c8d2e47")
        #expect(chart.title == "Apple vs Microsoft")
        #expect(chart.subtitle == "Annual reports")
        #expect(chart.periodLabel == "FY2022 – FY2024")
        #expect(chart.source == "FMP")
        #expect(chart.footnote == "VOO: data unavailable on our plan")
        #expect(chart.panels.count == 2)

        let revenue = chart.panels[0]
        #expect(revenue.kind == .bar)
        #expect(revenue.format == .currency)
        #expect(revenue.currency == "USD")
        #expect(revenue.headline == nil)
        #expect(revenue.periods == ["FY2022", "FY2023", "FY2024"])
        #expect(revenue.series.map(\.symbol) == ["AAPL", "MSFT"])
        #expect(revenue.series[1].values == [198_270_000_000, nil, 245_122_000_000])

        let margin = chart.panels[1]
        #expect(margin.kind == .line)
        #expect(margin.format == .percent)
        #expect(margin.currency == nil)
        #expect(margin.headline == AIAssistantChartHeadline(value: 0.4621, caption: "AAPL · Gross Profit Margin · FY2024"))
    }

    @Test("A chart survives an encode and a reload of the conversation")
    func conversationRoundTrip() throws {
        let message = try JSONDecoder().decode(AIAssistantTurnResponse.self, from: goldenData()).message
        let conversation = AIConversationResponse(
            id: "c1", title: "T", messages: [message], createdAt: message.createdAt, updatedAt: message.createdAt
        )
        let reloaded = try JSONDecoder.stockPlanShared.decode(
            AIConversationResponse.self, from: JSONEncoder().encode(conversation)
        )
        #expect(reloaded == conversation)
        #expect(reloaded.messages[0].chart?.panels.count == 2)
    }

    @Test("Another version, or a chart with no panels, is no chart")
    func unusableChart() throws {
        try expectTextOnly(turn { $0["version"] = 2 }, "version 2")
        try expectTextOnly(turn { $0["version"] = nil }, "no version")
        try expectTextOnly(turn { $0["panels"] = [Any]() }, "no panels")
        try expectTextOnly(turn { $0["panels"] = NSNull() }, "null panels")
        try expectTextOnly(turn { $0["panels"] = "soon" }, "panels of another type")
    }

    @Test("A chart that is not an object is no chart")
    func chartOfAnotherType() throws {
        for value in [NSNull(), "chart", 7, [1, 2]] as [Any] {
            var object = try #require(JSONSerialization.jsonObject(with: goldenData()) as? [String: Any])
            var message = try #require(object["message"] as? [String: Any])
            message["chart"] = value
            object["message"] = message
            object["chart"] = value
            let data = try JSONSerialization.data(withJSONObject: object)
            try expectTextOnly(JSONDecoder().decode(AIAssistantTurnResponse.self, from: data), "chart = \(value)")
        }
    }

    @Test("A null or missing list drops the chart and keeps the text", arguments: ["periods", "series"])
    func panelListMissing(key: String) throws {
        try expectTextOnly(turnChangingLastPanel { $0[key] = NSNull() }, "null \(key)")
        try expectTextOnly(turnChangingLastPanel { $0[key] = nil }, "missing \(key)")
    }

    @Test("Null or missing values drop the chart and keep the text")
    func valuesMissing() throws {
        for value in [NSNull(), nil] as [Any?] {
            try expectTextOnly(turnChangingLastPanel { panel in
                var series = panel["series"] as? [[String: Any]] ?? []
                series[0]["values"] = value
                panel["series"] = series
            }, "values = \(String(describing: value))")
        }
    }

    @Test("A null panel or a null series drops the chart and keeps the text")
    func nullElements() throws {
        try expectTextOnly(turn { $0["panels"] = ($0["panels"] as? [Any] ?? []) + [NSNull()] }, "null panel")
        try expectTextOnly(
            turnChangingLastPanel { $0["series"] = ($0["series"] as? [Any] ?? []) + [NSNull()] },
            "null series"
        )
    }

    @Test("A malformed chart in a stored message does not fail the conversation")
    func transcriptSurvives() throws {
        let json = """
        {"id":"c1","title":"T","createdAt":"2026-12-02T09:30:00Z","updatedAt":"2026-12-02T09:30:00Z","messages":[
        {"id":"m1","conversationId":"c1","role":"assistant","content":"One","createdAt":"2026-12-02T09:30:00Z","chart":{"version":1,"panels":[null]}},
        {"id":"m2","conversationId":"c1","role":"assistant","content":"Two","createdAt":"2026-12-02T09:30:00Z"}]}
        """
        let conversation = try JSONDecoder.stockPlanShared.decode(AIConversationResponse.self, from: Data(json.utf8))
        #expect(conversation.messages.map(\.content) == ["One", "Two"])
        #expect(conversation.messages[0].chart == nil)
    }

    @Test("An unknown kind or format keeps the chart")
    func unknownKindAndFormat() throws {
        let decoded = try turnChangingLastPanel { $0["kind"] = "candlestick"; $0["format"] = "basisPoints" }
        let panel = try #require(decoded.message.chart?.panels.last)
        #expect(panel.kind == .line)
        #expect(panel.format == .other)
    }

    @Test("A values array shorter or longer than the periods still decodes")
    func lengthMismatch() throws {
        for values in [[0.4], [0.1, 0.2, 0.3, 0.4, 0.5], []] as [[Double]] {
            let decoded = try turnChangingLastPanel { panel in
                var series = panel["series"] as? [[String: Any]] ?? []
                series[0]["values"] = values
                panel["series"] = series
            }
            #expect(decoded.message.chart?.panels.last?.series.first?.values == values)
        }
    }
}
