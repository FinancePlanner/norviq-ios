import Foundation
import os
import StockPlanShared
import UIKit
import XCTest
@testable import financeplan

private struct CadenceShareServiceStub: CadenceShareServicing {
  /// Every image asked for, as "shape/symbol" or "shape/A+B" for an overview.
  let asked = OSAllocatedUnfairLock(initialState: [String]())
  var set: @Sendable () throws -> CadenceShareSetDTO
  var picture: @Sendable (String) throws -> CadenceShareFile

  func shareSet(symbols _: [String], language _: String) async throws -> CadenceShareSetDTO { try set() }

  func image(symbol: String, shape: CadenceShareShape, language _: String) async throws -> CadenceShareFile {
    try answer("\(shape.rawValue)/\(symbol)")
  }

  func overview(symbols: [String], shape: CadenceShareShape, language _: String) async throws -> CadenceShareFile {
    try answer("\(shape.rawValue)/\(symbols.joined(separator: "+"))")
  }

  private func answer(_ name: String) throws -> CadenceShareFile {
    asked.withLock { $0.append(name) }
    return try picture(name)
  }
}

@MainActor
final class CadenceShareSetTests: XCTestCase {
  // Nonisolated: BaseHTTPClient sends requests from a @concurrent context.
  nonisolated private struct SessionStub: HTTPClientSession {
    let handler: @Sendable (URLRequest) throws -> (Data, URLResponse)
    func data(for request: URLRequest) async throws -> (Data, URLResponse) { try handler(request) }
  }

  private var folder = URL(fileURLWithPath: "/")

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "cadence-share-tests-\(UUID().uuidString)")
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folder)
  }

  // MARK: - Made-up posts

  private func item(_ symbol: String = "NFLX", held: Bool = true, extra: [CadenceShareLineDTO] = []) -> CadenceShareItemDTO {
    let lines = [
      CadenceShareLineDTO(kind: "title", text: "$\(symbol)", isPrivate: false),
      CadenceShareLineDTO(kind: "price", text: "Price: $64.09, 29 Dec 2026", isPrivate: false),
      CadenceShareLineDTO(kind: "amount", text: "Amount invested: $1,500.00", isPrivate: true),
      CadenceShareLineDTO(kind: "share", text: "Portfolio share: 12.5%", isPrivate: true),
      CadenceShareLineDTO(kind: "averagePrice", text: "Average price: $75.00", isPrivate: true),
      CadenceShareLineDTO(kind: "why", text: "Low against its own price trend.", isPrivate: false)
    ]
    return CadenceShareItemDTO(
      symbol: symbol, name: nil, zone: "x3", asOf: "2026-12-29",
      lines: lines.filter { held || !$0.isPrivate } + extra
    )
  }

  private func png() throws -> Data {
    let size = CGSize(width: 16, height: 9)
    return try XCTUnwrap(UIGraphicsImageRenderer(size: size).image { $0.fill(CGRect(origin: .zero, size: size)) }.pngData())
  }

  private func service(_ items: [CadenceShareItemDTO], skipped: [String] = []) throws -> CadenceShareServiceStub {
    let data = try png()
    let set = CadenceShareSetDTO(
      items: items, skipped: skipped.map { CadenceShareSkippedDTO(symbol: $0, reason: "pending") }
    )
    return CadenceShareServiceStub(set: { set }, picture: { name in
      CadenceShareFile(data: data, fileName: "norviq-cadence-\(name.split(separator: "/")[1]).png")
    })
  }

  private func model(_ service: CadenceShareServiceStub) -> CadenceShareSetModel {
    CadenceShareSetModel(symbols: ["NFLX", "NVDA"], language: "en", service: service, folder: folder)
  }

  // MARK: - Texts

  func testATextStartsWithoutAPrivateFigure() async {
    let text = CadenceShareText.first(item(), position: 1, of: 1)
    XCTAssertEqual(text, "$NFLX\nPrice: $64.09, 29 Dec 2026\nLow against its own price trend.")
    XCTAssertTrue(CadenceShareText.first(item(), position: 2, of: 3).hasPrefix("2. $NFLX\n"))
  }

  func testPrivateLinesGoInOrderWhicheverComesFirst() async {
    var text = CadenceShareText.first(item(), position: 1, of: 2)
    for kind in [CadenceSharePrivateKind.averagePrice, .amount, .share] {
      text = CadenceShareText.setting(kind, on: true, in: text, item: item())
    }
    XCTAssertEqual(text, "1. " + item().lines.map(\.text).joined(separator: "\n"))
  }

  func testASwitchKeepsWhatTheUserTyped() async {
    let typed = CadenceShareText.first(item(), position: 1, of: 1)
      .replacingOccurrences(of: "Low against its own price trend.", with: "My view.")
    let on = CadenceShareText.setting(.amount, on: true, in: typed, item: item())
    XCTAssertTrue(on.contains("29 Dec 2026\nAmount invested: $1,500.00\nMy view."), on)
    XCTAssertEqual(CadenceShareText.setting(.amount, on: false, in: on, item: item()), typed)

    let edited = on.replacingOccurrences(of: "$1,500.00", with: "about $1.5k")
    XCTAssertEqual(CadenceShareText.setting(.amount, on: false, in: edited, item: item()), typed)
    XCTAssertEqual(CadenceShareText.setting(.amount, on: true, in: edited, item: item()), on)
    XCTAssertEqual(CadenceShareText.setting(.share, on: true, in: "gm", item: item()), "gm\nPortfolio share: 12.5%")
    XCTAssertEqual(CadenceShareText.setting(.share, on: true, in: "gm", item: item(held: false)), "gm")
  }

  /// A newer server may send a private kind this version has no switch for.
  func testAnUnknownPrivateLineStaysHidden() async {
    let newer = item(held: false, extra: [CadenceShareLineDTO(kind: "dividends", text: "Dividends: $5", isPrivate: true)])
    XCTAssertEqual(CadenceShareText.offeredKinds([newer]), [])
    XCTAssertFalse(CadenceShareText.first(newer, position: 1, of: 1).contains("Dividends"))
    XCTAssertEqual(CadenceShareText.offeredKinds([newer, item()]), [.amount, .share, .averagePrice])
  }

  // MARK: - The set

  func testLoadsTextsAndImagesOneShapeAtATime() async throws {
    let service = try service([item(), item("NVDA", held: false)], skipped: ["NEWCO"])
    let model = model(service)
    await model.loadImages()
    XCTAssertEqual(service.asked.withLock { $0 }, [], "No image before there is a set")

    await model.load()
    await model.loadImages()
    XCTAssertEqual(model.phase, .ready)
    XCTAssertEqual(model.skipped, ["NEWCO"])
    XCTAssertEqual(model.posts, [.overview, .stock("NFLX"), .stock("NVDA")])
    XCTAssertTrue(model.texts["NVDA"]?.hasPrefix("2. $NVDA") ?? false)
    XCTAssertEqual(service.asked.withLock { $0 }, ["wide/NFLX+NVDA", "wide/NFLX", "wide/NVDA"])
    guard case let .loaded(picture)? = model.image(.stock("NFLX")) else { return XCTFail("no image") }
    XCTAssertEqual(picture.file.lastPathComponent, "norviq-cadence-NFLX.png")
    XCTAssertEqual(try Data(contentsOf: picture.file), try png())

    model.showsOverview = false
    model.shape = .portrait
    await model.loadImages()
    model.shape = .wide
    await model.loadImages()
    XCTAssertEqual(service.asked.withLock { $0 }.suffix(2), ["portrait/NFLX", "portrait/NVDA"], "Nothing is asked twice")
  }

  func testOneStockHasNoOverviewAndNoNumber() async throws {
    let model = model(try service([item()]))
    await model.load()
    XCTAssertEqual(model.posts, [.stock("NFLX")])
    XCTAssertEqual(model.texts["NFLX"]?.hasPrefix("$NFLX"), true)
  }

  func testAFailedImageDoesNotStopTheOthersAndCanBeRetried() async throws {
    var service = try service([item(), item("NVDA")])
    let good = service.picture
    let isDown = OSAllocatedUnfairLock(initialState: true)
    service.picture = { name in
      if name == "wide/NFLX", isDown.withLock({ $0 }) { throw URLError(.timedOut) }
      if name == "wide/NFLX+NVDA" { return CadenceShareFile(data: Data("<html>".utf8), fileName: "x.png") }
      return try good(name)
    }
    let model = model(service)
    await model.load()
    await model.loadImages()
    XCTAssertEqual(model.image(.stock("NFLX")), .failed)
    XCTAssertEqual(model.image(.overview), .failed, "Not an image")
    guard case .loaded? = model.image(.stock("NVDA")) else { return XCTFail("the next image did not load") }

    isDown.withLock { $0 = false }
    let before = model.imageRequest
    model.retryImage(.stock("NFLX"))
    XCTAssertNotEqual(model.imageRequest, before, "The screen's task must start again")
    await model.loadImages()
    guard case .loaded? = model.image(.stock("NFLX")) else { return XCTFail("the retry did not load") }
  }

  func testEditsAreKnownAndSurviveAnotherLoad() async throws {
    let model = model(try service([item(), item("NVDA", held: false)]))
    await model.load()
    XCTAssertFalse(model.hasEdits)
    model.setShown(.share, true)
    model.setShown(.amount, true)
    XCTAssertFalse(model.hasEdits, "A switch is not an edit")
    XCTAssertEqual(model.texts["NVDA"]?.contains("invested"), false)
    model.texts["NVDA"] = "gm"
    XCTAssertTrue(model.hasEdits)
    await model.load()
    XCTAssertEqual(model.texts["NVDA"], "gm")
  }

  func testOffIsToldFromAFailure() async throws {
    var service = try service([])
    service.set = { throw CadenceHTTPClient.Error.rejected(status: 404, message: nil) }
    let off = model(service)
    await off.load()
    XCTAssertEqual(off.phase, .off)
    service.set = { throw CadenceHTTPClient.Error.api("down") }
    let down = model(service)
    await down.load()
    XCTAssertEqual(down.phase, .failed("down"))
  }

  // MARK: - Requests

  func testAsksForSetAndImagesWithARenewedToken() async throws {
    let urls = OSAllocatedUnfairLock(initialState: [String]())
    let client = CadenceHTTPClient(
      baseURL: try XCTUnwrap(URL(string: "https://api.example.com")),
      session: SessionStub { request in
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer renewed")
        let url = try XCTUnwrap(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let sorted = query.map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        urls.withLock { $0.append("\(url.path(percentEncoded: true))?\(sorted)") }
        let headers = ["Content-Disposition": #"inline; filename="norviq-cadence-brk.b.png""#]
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
        return (Data(#"{"items":[],"skipped":[]}"#.utf8), response)
      },
      authTokenProvider: { "renewed" }
    )
    _ = try await client.shareSet(symbols: ["BRK.B", "NVDA"], language: "pt-PT")
    let file = try await client.shareImage(symbol: "BRK.B", shape: .portrait, language: "pt-PT")
    _ = try await client.shareOverview(symbols: ["BRK.B", "NVDA"], shape: .wide, language: "en")
    XCTAssertEqual(file.fileName, "norviq-cadence-brk.b.png")
    XCTAssertEqual(urls.withLock { $0 }, [
      "/v1/cadence/share?lang=pt-PT&symbols=BRK.B,NVDA",
      "/v1/cadence/share/stocks/BRK.B?lang=pt-PT&shape=portrait",
      "/v1/cadence/share/overview?lang=en&shape=wide&symbols=BRK.B,NVDA"
    ])
  }

  func testOnlyAMonthlyReadingInARealZoneCanBeShared() async {
    func detail(_ zone: CadenceZoneKind) -> CadenceStockDetailDTO {
      let reading = CadenceZoneDTO(
        zone: zone, cappedZone: zone, multiplier: 2, guardReason: nil, guardChecked: true,
        periodEnd: "2026-12-31", asOf: "2026-12-18", close: 60, trend: 70, distance: -0.1, percentile: 0.2,
        sampleCount: 120, touchZone: nil, ruleVersion: 3, basis: "trend", trendZone: zone, trendPercentile: 0.2,
        valuationZone: nil, valuationPercentile: nil, shortHistory: nil, historyMonths: 54
      )
      return CadenceStockDetailDTO(
        symbol: "rklb", status: "ready",
        timeframes: ["M": CadenceTimeframeDTO(locked: false, confirmed: nil, forming: reading, history: [], valuation: nil)],
        rules: CadenceRulesDTO(version: 3, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "trend")
      )
    }
    XCTAssertEqual(CadenceShareRequest(detail: detail(.x2))?.symbols, ["RKLB"])
    XCTAssertNil(CadenceShareRequest(detail: detail(.insufficient)))
    XCTAssertNil(CadenceShareRequest(detail: detail(.unknown)))
    XCTAssertNil(CadenceShareRequest(detail: .fixture()))
  }
}
