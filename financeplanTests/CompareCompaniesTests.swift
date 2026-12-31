import Foundation
import os
import UIKit
import XCTest
@testable import financeplan

private struct ComparisonServiceStub: MarketShareServicing {
  let answer: @Sendable ([String], String) async throws -> MarketShareFile

  func image(_: MarketShareCard, language _: String) async throws -> MarketShareFile { throw URLError(.unknown) }
  func comparison(_ symbols: [String], language: String) async throws -> MarketShareFile {
    try await answer(symbols, language)
  }
}

private struct AssetSearchStub: AssetSearchServicing {
  let answer: @Sendable (String) async throws -> [AssetSearchResult]
  func searchAssets(query: String, includeReturns _: Bool) async throws -> [AssetSearchResult] { try await answer(query) }
}

@MainActor
final class CompareCompaniesTests: XCTestCase {
  nonisolated private struct SessionStub: HTTPClientSession {
    let handler: @Sendable (URLRequest) throws -> (Data, URLResponse)
    func data(for request: URLRequest) async throws -> (Data, URLResponse) { try handler(request) }
  }

  private var folder = URL(fileURLWithPath: "/")

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "compare-tests-\(UUID().uuidString)")
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func png() throws -> Data {
    let size = CGSize(width: 2, height: 2)
    return try XCTUnwrap(UIGraphicsImageRenderer(size: size).image { $0.fill(CGRect(origin: .zero, size: size)) }.pngData())
  }

  private func model(
    _ symbols: [String], _ answer: @escaping @Sendable ([String], String) async throws -> MarketShareFile
  ) -> CompareCompaniesModel {
    CompareCompaniesModel(symbols: symbols, service: ComparisonServiceStub(answer: answer), folder: folder)
  }

  // MARK: - Companies

  func testOnlySymbolsAnImageCanHold() {
    XCTAssertEqual(CompareCompaniesModel.comparable([" nvda", "BRK-B", "7203.T", "NVDA", "", "TOOLONGX"]), ["NVDA", "BRK.B"])
    XCTAssertEqual(CompareCompaniesModel.comparable(["A", "B", "C", "D"]), ["A", "B", "C"])
  }

  func testAddsUpToThreeAndKeepsTheOrder() {
    let model = model(["NVDA"]) { _, _ in throw URLError(.unknown) }
    for symbol in ["AMD", "NVDA", "AVGO", "INTC"] { model.add(symbol) }
    XCTAssertEqual(model.symbols, ["NVDA", "AMD", "AVGO"])
    XCTAssertTrue(model.isFull)
    model.remove("NVDA")
    XCTAssertEqual(model.title, "AMD vs AVGO")
    XCTAssertFalse(model.isFull)
  }

  func testOffersEachCompanyOnceAndNoneThatIsChosenOrNotCovered() {
    let model = model(["NVDA"]) { _, _ in throw URLError(.unknown) }
    let found = ["NVDA", "AMD", "AMD", "7203.T", "BRK-B"].map { AssetSearchResult(symbol: $0, name: $0, exchange: nil) }
    XCTAssertEqual(model.offered(found).map(\.symbol), ["AMD", "BRK.B"])
  }

  // MARK: - Image

  func testTheSharedFileIsTheOneShown() async throws {
    let data = try png()
    let asked = OSAllocatedUnfairLock(initialState: 0)
    let model = model(["NVDA", "AMD"]) { symbols, language in
      asked.withLock { $0 += 1 }
      XCTAssertEqual(symbols, ["NVDA", "AMD"])
      XCTAssertEqual(language, "pt-PT")
      return MarketShareFile(data: data, fileName: "norviq-nvda-amd-2026-12-29.png")
    }
    let told = await model.load(language: "pt-PT")
    XCTAssertTrue(told)
    guard case let .ready(ready) = model.state else { return XCTFail("\(model.state)") }
    XCTAssertEqual(ready.file.lastPathComponent, "norviq-nvda-amd-2026-12-29.png")
    XCTAssertEqual(try Data(contentsOf: ready.file), data)
    XCTAssertEqual(ready.message, "NVDA vs AMD · https://www.norviq.org/compare/nvda-vs-amd?lang=pt-PT")

    // Back on the screen: nothing to load or to tell again.
    let again = await model.load(language: "pt-PT")
    XCTAssertFalse(again)
    XCTAssertEqual(asked.withLock { $0 }, 1)
  }

  func testThePageOfAComparison() {
    XCTAssertEqual(
      CompareCompaniesModel.page(of: ["BRK.B", "V", "KO"], language: "en").absoluteString,
      "https://www.norviq.org/compare/brk.b-vs-v-vs-ko"
    )
  }

  func testAnImageFromAWhileAgoIsAskedForAgain() async throws {
    let data = try png()
    var time = Date(timeIntervalSince1970: 0)
    let service = ComparisonServiceStub { _, _ in MarketShareFile(data: data, fileName: "a.png") }
    let model = CompareCompaniesModel(symbols: ["NVDA", "AMD"], service: service, folder: folder, now: { time })
    await model.load(language: "en")
    time += 4 * 60
    let soon = await model.load(language: "en")
    time += 2 * 60
    let later = await model.load(language: "en")
    XCTAssertEqual([soon, later], [false, true])
  }

  /// The server's file name is the same for the same companies and day.
  func testEachScreenKeepsItsOwnFile() async throws {
    let data = try png()
    var files: [URL] = []
    for _ in 0 ..< 2 {
      let model = model(["NVDA", "AMD"]) { _, _ in MarketShareFile(data: data, fileName: "a.png") }
      await model.load(language: "en")
      if case let .ready(ready) = model.state { files.append(ready.file) }
    }
    XCTAssertEqual(Set(files).count, 2)
  }

  func testNoImageForOneCompany() async {
    let model = model(["NVDA"]) { _, _ in
      XCTFail("asked")
      throw URLError(.unknown)
    }
    await model.load(language: "en")
    guard case .choosing = model.state else { return XCTFail("\(model.state)") }
  }

  func testAfterAFailureItAsksAgain() async throws {
    let data = try png()
    let asked = OSAllocatedUnfairLock(initialState: 0)
    let model = model(["NVDA", "AMD"]) { _, _ in
      if asked.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.timedOut) }
      return MarketShareFile(data: data, fileName: "a.png")
    }
    await model.load(language: "en")
    guard case .failed(.unavailable) = model.state else { return XCTFail("\(model.state)") }
    await model.load(language: "en")
    guard case .ready = model.state else { return XCTFail("\(model.state)") }
  }

  func testSomethingThatIsNotAnImageIsAFailure() async {
    let model = model(["NVDA", "AMD"]) { _, _ in MarketShareFile(data: Data("<html>".utf8), fileName: "a.png") }
    await model.load(language: "en")
    guard case .failed(.notAnImage) = model.state else { return XCTFail("\(model.state)") }
  }

  /// The answer for companies that are no longer chosen must not be shown.
  func testALateAnswerIsDropped() async throws {
    let data = try png()
    let (gate, open) = AsyncStream.makeStream(of: Void.self)
    let (reached, reach) = AsyncStream.makeStream(of: Void.self)
    let model = model(["NVDA", "TSM"]) { symbols, _ in
      guard symbols.contains("TSM") else { return MarketShareFile(data: data, fileName: "a.png") }
      reach.yield()
      // Unstructured, so that a cancel does not end the wait.
      await Task { for await _ in gate { break } }.value
      throw MarketComparisonError.notCovered(symbol: "TSM")
    }
    let late = Task { await model.load(language: "en") }
    for await _ in reached { break }
    late.cancel()
    model.remove("TSM")
    model.add("AMD")
    await model.load(language: "en")
    open.yield()
    let told = await late.value
    XCTAssertFalse(told)
    guard case .ready = model.state else { return XCTFail("\(model.state)") }
  }

  // MARK: - Server

  private func service(status: Int, body: String) throws -> DefaultComparison {
    DefaultComparison(client: MarketShareHTTPClient(
      baseURL: try XCTUnwrap(URL(string: "https://api.example.com")),
      session: SessionStub { request in
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.path(), "/v1/market/share/comparison")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(Set(items), [URLQueryItem(name: "symbols", value: "NVDA,TSM"), URLQueryItem(name: "lang", value: "pt-PT")])
        XCTAssertEqual(request.timeoutInterval, 30)
        return (Data(body.utf8), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
      },
      authTokenProvider: { "token-1" }
    ))
  }

  private struct DefaultComparison: MarketShareServicing {
    let client: MarketShareHTTPClient
    func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile { try await client.image(card, language: language) }
    func comparison(_ symbols: [String], language: String) async throws -> MarketShareFile {
      try await client.comparison(symbols, language: language)
    }
  }

  func testNamesTheCompanyTheServerRefuses() async throws {
    let body = #"{"error":true,"reason":"x","code":"comparison_not_covered","details":{"symbol":"TSM"}}"#
    let model = CompareCompaniesModel(symbols: ["NVDA", "TSM"], service: try service(status: 422, body: body), folder: folder)
    await model.load(language: "pt-PT")
    guard case .refused(symbol: "TSM") = model.state else { return XCTFail("\(model.state)") }
  }

  func testServerErrors() async throws {
    let expired = CompareCompaniesModel(symbols: ["NVDA", "TSM"], service: try service(status: 401, body: "{}"), folder: folder)
    await expired.load(language: "pt-PT")
    guard case .failed(.session) = expired.state else { return XCTFail("\(expired.state)") }

    let down = CompareCompaniesModel(symbols: ["NVDA", "TSM"], service: try service(status: 502, body: #"{"reason":"x"}"#), folder: folder)
    await down.load(language: "pt-PT")
    guard case .failed(.unavailable) = down.state else { return XCTFail("\(down.state)") }
  }

  // MARK: - Search

  /// A search that a newer one replaced must not say "cancelled".
  func testAReplacedSearchSaysNothing() async throws {
    let search = AssetSearchViewModel(service: AssetSearchStub { query in
      if query == "nvid" { try await Task.sleep(for: .seconds(60)) }
      return [AssetSearchResult(symbol: "AMD", name: "AMD", exchange: nil)]
    }, includeReturns: false)
    search.query = "nvid"
    search.queryChanged()
    while !search.isLoading { try await Task.sleep(for: .milliseconds(10)) }
    search.query = "amd"
    search.queryChanged()
    while search.answered != "amd" {
      XCTAssertNil(search.errorMessage)
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(search.results.map(\.symbol), ["AMD"])
    XCTAssertFalse(search.isLoading)

    // Cleared, it has no answer for the same query typed again.
    search.query = ""
    search.queryChanged()
    XCTAssertEqual(search.answered, "")
  }

  @TaskLocal private static var bound = false

  /// See MarketBriefExportTests: a synthesised isolated deinit aborts here.
  func testFreedOnTheMainThreadOutsideATaskWithATaskLocalBound() {
    Self.$bound.withValue(true) { _ = model([]) { _, _ in throw URLError(.unknown) } }
  }

  func testTextsAreInPortuguese() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: repo.appending(path: "financeplan/Localizable.xcstrings"))
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
    for key in [
      "Compare companies", "Share image", "Share comparison", "Choose two or three companies.",
      "You can add one more.", "Remove a company to add another one.",
      "Only US-listed companies that report in dollars are covered.", "Collecting the figures…",
      "Comparison of %@", "We don’t have complete figures for %@. Remove it and choose another company.",
      "We don’t have complete figures for these companies.", "Couldn't get the image. Try again in a minute.",
      "Search is unavailable. Try again in a minute.", "No matches for “%@”", "Add %@, %@", "Remove %@",
      "Search by symbol or name", "Searching...", "Try again", "Your session expired."
    ] {
      let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
      let languages = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
      XCTAssertNotNil(languages["pt-PT"], key)
    }
  }
}
