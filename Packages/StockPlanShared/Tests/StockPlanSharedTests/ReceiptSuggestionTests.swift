import Foundation
import Testing
@testable import StockPlanShared

@Suite("Receipt suggestion")
struct ReceiptSuggestionTests {
    private let decoder = JSONDecoder.stockPlanShared

    /// An `/ocr` answer for a read receipt, with `suggestion` as given.
    private func scan(suggestion: String?) throws -> ReceiptDraftResponse {
        let field = suggestion.map { #","suggestion":\#($0)"# } ?? ""
        let json = #"{"recognized":true,"draft":{"confidence":0.6,"source":"ocr","total":15.0}\#(field)}"#
        return try decoder.decode(ReceiptDraftResponse.self, from: Data(json.utf8))
    }

    @Test("A suggestion from past spending decodes with its category")
    func decodesHistory() throws {
        let response = try scan(
            suggestion: #"{"pillar":"fun","categoryId":"c1","categoryName":"Eating out","basis":"history"}"#
        )
        #expect(response.suggestion == ReceiptSuggestion(
            pillar: .fun, categoryId: "c1", categoryName: "Eating out", basis: "history"
        ))
    }

    @Test("A model's suggestion has a pillar only")
    func decodesModel() throws {
        let response = try scan(suggestion: #"{"pillar":"futureYou","basis":"model"}"#)
        #expect(response.suggestion == ReceiptSuggestion(pillar: .futureYou, basis: "model"))
    }

    @Test("Past spending may name a pillar the user created")
    func keepsCustomPillarFromHistory() throws {
        let response = try scan(
            suggestion: #"{"pillar":"travelFund","categoryId":"c1","categoryName":"Hotels","basis":"history"}"#
        )
        #expect(response.suggestion == ReceiptSuggestion(
            pillar: "travelFund", categoryId: "c1", categoryName: "Hotels", basis: "history"
        ))
    }

    @Test("An unreadable suggestion is dropped, and the receipt is kept", arguments: [
        nil,
        "null",
        "{}",
        "[]",
        #""fun""#,
        #"{"pillar":"fun"}"#,
        #"{"pillar":"","basis":"history"}"#,
        #"{"pillar":7,"basis":"history"}"#,
        #"{"pillar":"groceries"}"#,
        #"{"pillar":"groceries","basis":"model"}"#,
        #"{"pillar":"groceries","basis":"other"}"#,
        #"{"pillar":"fun","categoryId":7,"basis":"history"}"#,
    ])
    func unreadableIsNil(suggestion: String?) throws {
        let response = try scan(suggestion: suggestion)
        #expect(response.suggestion == nil)
        #expect(response.recognized)
        #expect(response.draft?.total == 15.0)
    }

    @Test("One unreadable suggestion does not fail the batch")
    func batchSurvives() throws {
        let json = #"""
        {"results":[
          {"recognized":true,"draft":{"confidence":0.6,"source":"ocr"},"suggestion":{"pillar":"groceries","basis":"model"}},
          {"recognized":true,"draft":{"confidence":0.6,"source":"ocr"},"suggestion":{"pillar":"fun","basis":"model"}},
          {"recognized":false}
        ]}
        """#
        let batch = try decoder.decode(ReceiptBatchScanResponse.self, from: Data(json.utf8))
        #expect(batch.results.map(\.suggestion?.pillar) == [nil, .fun, nil])
    }

    @Test("A scan with a suggestion round-trips")
    func roundTrips() throws {
        let response = ReceiptDraftResponse(
            recognized: true,
            draft: ReceiptDraft(total: 15, confidence: 1, source: .qr),
            suggestion: ReceiptSuggestion(pillar: .fun, categoryId: "c1", categoryName: "Eating out", basis: "history")
        )
        let decoded = try decoder.decode(ReceiptDraftResponse.self, from: JSONEncoder().encode(response))
        #expect(decoded == response)
    }

    @Test("The lookup answers {} when it has nothing to suggest")
    func lookupAnswers() throws {
        func lookup(_ json: String) throws -> ReceiptSuggestion? {
            try decoder.decode(ReceiptSuggestionResponse.self, from: Data(json.utf8)).suggestion
        }
        #expect(try lookup("{}") == nil)
        #expect(try lookup(#"{"suggestion":{"pillar":"","basis":"history"}}"#) == nil)
        #expect(try lookup(#"{"suggestion":{"pillar":"fun","basis":"history"}}"#)?.pillar == .fun)
        #expect(try lookup(#"{"suggestion":{"pillar":"travelFund","basis":"history"}}"#)?.pillar == "travelFund")
    }

    @Test("The lookup sends the merchant's tax ID and name, and nothing else")
    func lookupRequest() throws {
        let data = try JSONEncoder().encode(ReceiptSuggestionRequest(taxId: "500000001", merchant: "Shop"))
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(body == ["taxId": "500000001", "merchant": "Shop"])
    }
}
