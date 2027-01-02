import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// Keeps the request and answers with an empty list.
private final class DipsSessionStub: HTTPClientSession, @unchecked Sendable {
  private(set) var requests: [URLRequest] = []

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    requests.append(request)
    let url = try XCTUnwrap(request.url)
    let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
    return (Data(#"{"asOf":null,"items":[]}"#.utf8), response)
  }
}

@MainActor
final class DipsEndpointTests: XCTestCase {
  func testTheListAsksForHoldings() async throws {
    let session = DipsSessionStub()
    let client = DipsHTTPClient(baseURL: URL(string: "https://api.example.com")!, session: session)

    let list = try await client.holdings()

    XCTAssertEqual(session.requests.count, 1)
    XCTAssertEqual(session.requests.first?.httpMethod, "GET")
    XCTAssertEqual(session.requests.first?.url?.absoluteString, "https://api.example.com/v1/dips?scope=holdings")
    XCTAssertTrue(list.items.isEmpty)
  }
}
