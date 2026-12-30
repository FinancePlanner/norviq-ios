import Foundation
import os
import UIKit
import XCTest
@testable import financeplan

private struct MarketShareServiceStub: MarketShareServicing {
  let answer: @Sendable (MarketShareCard, String) async throws -> MarketShareFile

  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile {
    try await answer(card, language)
  }
  func comparison(_: [String], language _: String) async throws -> MarketShareFile { throw URLError(.unsupportedURL) }
}

private struct AuthSessionManagerStub: AuthSessionManaging {
  let token: String

  func restoreSessionIfNeeded() async -> Bool { false }
  func validAccessToken() async throws -> String? { token }
  func refreshAccessToken(rejected _: String) async throws -> String? { nil }
  func logout() async {}
  func invalidateSession() async {}
  func invalidateSession(rejected _: String) async {}
}

@MainActor
final class MarketShareTests: XCTestCase {
  // Nonisolated: BaseHTTPClient sends requests from a @concurrent context.
  nonisolated private struct SessionStub: HTTPClientSession {
    let handler: @Sendable (URLRequest) throws -> (Data, URLResponse)
    func data(for request: URLRequest) async throws -> (Data, URLResponse) { try handler(request) }
  }

  private var folder = URL(fileURLWithPath: "/")

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "market-share-tests-\(UUID().uuidString)")
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func png() throws -> Data {
    try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }.pngData())
  }

  private func client(status: Int, headers: [String: String] = [:]) throws -> MarketShareHTTPClient {
    MarketShareHTTPClient(baseURL: try XCTUnwrap(URL(string: "https://api.example.com")), session: SessionStub { request in
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
      XCTAssertEqual(request.cachePolicy, .reloadRevalidatingCacheData)
      let url = try XCTUnwrap(request.url)
      XCTAssertEqual(url.absoluteString, "https://api.example.com/v1/market/share/heatmap?lang=pt-PT")
      XCTAssertEqual(request.timeoutInterval, 30)
      return (Data([1]), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)))
    }, authTokenProvider: { "token-1" })
  }

  func testAsksForTheCardInTheLanguageAndKeepsTheServersName() async throws {
    let named = try await client(status: 200, headers: ["Content-Disposition": #"inline; filename="norviq-heatmap-2026-12-28.png""#])
      .image(.heatmap, language: "pt-PT")
    XCTAssertEqual(named, MarketShareFile(data: Data([1]), fileName: "norviq-heatmap-2026-12-28.png"))

    let unsafe = try await client(status: 200, headers: ["Content-Disposition": #"inline; filename="../x.png""#])
      .image(.heatmap, language: "pt-PT")
    XCTAssertEqual(unsafe.fileName, "norviq-heatmap.png")
  }

  /// The manager renews a token that ran out; the stored one may be dead.
  func testTheTokenComesFromTheSessionManager() async throws {
    let service = DefaultMarketShareService(
      environmentManager: AppEnvironmentManager(),
      session: SessionStub { request in
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer renewed")
        let url = try XCTUnwrap(request.url)
        return (Data([1]), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
      },
      authSessionManager: AuthSessionManagerStub(token: "renewed")
    )
    let image = try await service.image(.mood, language: "en")
    XCTAssertEqual(image.data, Data([1]))
  }

  func testAServerErrorIsAnError() async throws {
    let client = try client(status: 502)
    do {
      _ = try await client.image(.heatmap, language: "pt-PT")
      XCTFail("a 502 gave an image")
    } catch MarketMoodHTTPClient.Error.unauthorized {
      XCTFail("a 502 is not about the session")
    } catch is MarketMoodHTTPClient.Error {}
  }

  func testShareHandsOverTheDownloadedFile() async throws {
    let data = try png()
    let model = MarketShareModel(service: MarketShareServiceStub { card, language in
      XCTAssertEqual(card, .mood)
      XCTAssertEqual(language, "pt-PT")
      return MarketShareFile(data: data, fileName: "norviq-mood-2026-12-24.png")
    }, folder: folder)

    await model.start(.mood, title: "Mood · Norviq", language: "pt-PT")?.value

    let file = try XCTUnwrap(model.ready?.file)
    XCTAssertEqual(file.lastPathComponent, "norviq-mood-2026-12-24.png")
    XCTAssertEqual(try Data(contentsOf: file), data)
    XCTAssertEqual(model.ready?.title, "Mood · Norviq")
    XCTAssertNil(model.failure)
    XCTAssertNil(model.loading)
  }

  func testAFailureOrSomethingThatIsNotAnImageIsSaid() async {
    let services = [
      MarketShareServiceStub { _, _ in throw URLError(.notConnectedToInternet) },
      MarketShareServiceStub { _, _ in
        MarketShareFile(data: Data("<html>".utf8), fileName: "norviq-mood.png")
      }
    ]
    for service in services {
      let model = MarketShareModel(service: service, folder: folder)
      await model.start(.mood, title: "Mood · Norviq", language: "en")?.value
      XCTAssertNotNil(model.failure)
      XCTAssertNil(model.ready)
      XCTAssertNil(model.loading)
    }
  }

  func testAnExpiredSessionIsNotAConnectionProblem() async throws {
    let expired = try client(status: 401)
    let model = MarketShareModel(service: MarketShareServiceStub { _, _ in
      try await expired.image(.heatmap, language: "pt-PT")
    }, folder: folder)
    await model.start(.heatmap, title: "", language: "pt-PT")?.value
    XCTAssertEqual(model.failure, .session)
  }

  private struct Gated {
    let model: MarketShareModel
    /// Lets the mood image arrive.
    let open: AsyncStream<Void>.Continuation
    /// How many downloads began.
    let asked: OSAllocatedUnfairLock<Int>
  }

  private func gatedModel() throws -> Gated {
    let data = try png()
    let (gate, open) = AsyncStream.makeStream(of: Void.self)
    let asked = OSAllocatedUnfairLock(initialState: 0)
    let model = MarketShareModel(service: MarketShareServiceStub { card, _ in
      asked.withLock { $0 += 1 }
      // Unstructured, so that a cancel does not end the wait: a late answer.
      if card == .mood { await Task { for await _ in gate { break } }.value }
      return MarketShareFile(data: data, fileName: "norviq-\(card.rawValue).png")
    }, folder: folder)
    return Gated(model: model, open: open, asked: asked)
  }

  private func waitForDownload(_ asked: OSAllocatedUnfairLock<Int>) async {
    while asked.withLock({ $0 }) == 0 { await Task.yield() }
  }

  /// One sheet, so one share at a time, also for two taps in the same turn.
  func testOneShareAtATime() async throws {
    let gated = try gatedModel()
    let (model, open, asked) = (gated.model, gated.open, gated.asked)
    let first = try XCTUnwrap(model.start(.mood, title: "", language: "en"))
    XCTAssertNil(model.start(.heatmap, title: "", language: "en"))
    XCTAssertEqual(model.loading, .mood)
    open.yield()
    await first.value
    XCTAssertEqual(asked.withLock { $0 }, 1)
    XCTAssertEqual(model.ready?.file.lastPathComponent, "norviq-mood.png")
    XCTAssertNil(model.loading)
  }

  func testNothingOpensAfterLeaving() async throws {
    let gated = try gatedModel()
    let (model, open, asked) = (gated.model, gated.open, gated.asked)
    let left = try XCTUnwrap(model.start(.mood, title: "", language: "en"))
    await waitForDownload(asked)
    model.cancel()
    XCTAssertNil(model.loading)
    open.yield()
    await left.value
    XCTAssertNil(model.ready)
    XCTAssertNil(model.failure)
  }

  /// Left before the download began: it never does.
  func testLeavingAtOnceAsksForNothing() async throws {
    let gated = try gatedModel()
    let (model, asked) = (gated.model, gated.asked)
    let left = try XCTUnwrap(model.start(.mood, title: "", language: "en"))
    model.cancel()
    gated.open.yield()
    await left.value
    XCTAssertEqual(asked.withLock { $0 }, 0)
    XCTAssertNil(model.failure)
  }

  func testALateAnswerLeavesTheNextShareAlone() async throws {
    let gated = try gatedModel()
    let (model, open, asked) = (gated.model, gated.open, gated.asked)
    let left = try XCTUnwrap(model.start(.mood, title: "", language: "en"))
    await waitForDownload(asked)
    model.cancel()
    let next = try XCTUnwrap(model.start(.movers, title: "", language: "en"))
    open.yield()
    await left.value
    await next.value
    XCTAssertEqual(model.ready?.file.lastPathComponent, "norviq-movers.png")
    XCTAssertNil(model.failure)
    XCTAssertNil(model.loading)
  }

  @TaskLocal private static var bound = false

  /// See MarketBriefExportTests: a synthesised isolated deinit aborts here.
  func testFreedOnTheMainThreadOutsideATaskWithATaskLocalBound() {
    Self.$bound.withValue(true) {
      _ = MarketShareModel(service: MarketShareServiceStub { _, _ in throw URLError(.unknown) }, folder: folder)
    }
  }

  /// "Save Image" in the share sheet ends an app that does not say why it adds to Photos.
  func testTheAppMayAddToPhotos() throws {
    let text = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String
    XCTAssertFalse(try XCTUnwrap(text).isEmpty)
  }

  func testEveryStringHasPortuguese() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: repo.appendingPathComponent("financeplan/Localizable.xcstrings"))
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let source = try String(contentsOf: repo.appendingPathComponent("financeplan/Features/Markets/MarketShare.swift"), encoding: .utf8)
    var keys = Set(CadenceStringsTests.literals(in: source).map { $0.replacingOccurrences(of: "§", with: "%@") })
    keys.formUnion([
      "Couldn't get the image", "Market mood", "Heat-map", "Movers", "size = cap · color = today",
      "The shared image shows the biggest moves among the 150 largest US companies."
    ])
    keys.remove("%@ · Norviq")
    XCTAssertTrue(keys.contains("Share image: %@"))
    for key in keys {
      let pt = (strings[key]?["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any]
      XCTAssertFalse((((pt?["stringUnit"] as? [String: Any])?["value"] as? String) ?? "").isEmpty, key)
    }
  }
}
