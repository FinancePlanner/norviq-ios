import Foundation
import UIKit
import XCTest
@testable import financeplan

private struct MarketShareServiceStub: MarketShareServicing {
  let answer: @Sendable (MarketShareCard, String) async throws -> MarketShareFile

  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile {
    try await answer(card, language)
  }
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
      let url = try XCTUnwrap(request.url)
      XCTAssertEqual(url.absoluteString, "https://api.example.com/v1/market/share/heatmap?lang=pt-PT")
      XCTAssertEqual(request.timeoutInterval, 30)
      return (Data([1]), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)))
    })
  }

  func testAsksForTheCardInTheLanguageAndKeepsTheServersName() async throws {
    let named = try await client(status: 200, headers: ["Content-Disposition": #"inline; filename="norviq-heatmap-2026-12-28.png""#])
      .image(.heatmap, language: "pt-PT")
    XCTAssertEqual(named, MarketShareFile(data: Data([1]), fileName: "norviq-heatmap-2026-12-28.png"))

    let unsafe = try await client(status: 200, headers: ["Content-Disposition": #"inline; filename="../x.png""#])
      .image(.heatmap, language: "pt-PT")
    XCTAssertEqual(unsafe.fileName, "norviq-heatmap.png")
  }

  func testAServerErrorIsAnError() async throws {
    let client = try client(status: 502)
    do {
      _ = try await client.image(.heatmap, language: "pt-PT")
      XCTFail("a 502 gave an image")
    } catch {}
  }

  func testShareHandsOverTheDownloadedFile() async throws {
    let data = try png()
    let model = MarketShareModel(service: MarketShareServiceStub { card, language in
      XCTAssertEqual(card, .mood)
      XCTAssertEqual(language, "pt-PT")
      return MarketShareFile(data: data, fileName: "norviq-mood-2026-12-24.png")
    }, folder: folder)

    await model.share(.mood, language: "pt-PT")

    let file = try XCTUnwrap(model.ready?.file)
    XCTAssertEqual(file.lastPathComponent, "norviq-mood-2026-12-24.png")
    XCTAssertEqual(try Data(contentsOf: file), data)
    XCTAssertFalse(model.failed)
    XCTAssertFalse(model.isLoading)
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
      await model.share(.mood, language: "en")
      XCTAssertTrue(model.failed)
      XCTAssertNil(model.ready)
      XCTAssertFalse(model.isLoading)
    }
  }

  func testEveryStringHasPortuguese() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: repo.appendingPathComponent("financeplan/Localizable.xcstrings"))
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let source = try String(contentsOf: repo.appendingPathComponent("financeplan/Features/Markets/MarketShare.swift"), encoding: .utf8)
    var keys = Set(CadenceStringsTests.literals(in: source).map { $0.replacingOccurrences(of: "§", with: "%@") })
    keys.formUnion([
      "Couldn't get the image", "Market mood", "Heat-map", "Movers",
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
