import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class BrokerServiceTests: XCTestCase {
  // Nonisolated: BaseHTTPClient sends requests from a @concurrent context, so
  // the session witness must not be main-actor-bound.
  nonisolated private final class SessionMock: HTTPClientSession, @unchecked Sendable {
    var handler: (@Sendable (URLRequest) throws -> (Data, URLResponse))?

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      guard let handler else {
        fatalError("SessionMock.handler must be configured before use")
      }
      return try handler(request)
    }
  }

  private final class AuthSessionManagerMock: AuthSessionManaging, @unchecked Sendable {
    var validAccessTokenCalls = 0
    var refreshAccessTokenCalls = 0
    var logoutCalls = 0
    var invalidateSessionCalls = 0
    var validAccessTokenResult: Result<String?, Error> = .failure(MockError.notConfigured)
    var refreshAccessTokenResult: Result<String?, Error> = .failure(MockError.notConfigured)

    func restoreSessionIfNeeded() async -> Bool { false }

    func validAccessToken() async throws -> String? {
      validAccessTokenCalls += 1
      return try validAccessTokenResult.get()
    }

    func refreshAccessToken(rejected _: String) async throws -> String? {
      refreshAccessTokenCalls += 1
      return try refreshAccessTokenResult.get()
    }

    func logout() async {
      logoutCalls += 1
    }

    func invalidateSession() async {
      invalidateSessionCalls += 1
    }
  }

  private enum MockError: Error {
    case notConfigured
  }

  func testPreviewCsvImport_UsesMultipartRequestAndProviderQuery() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )

    let expected = CsvImportPreviewResponse(
      provider: "generic",
      items: [.init(line: 2, symbol: "AAPL", shares: 10, buyPrice: 120, buyDate: "2026-01-10", notes: nil)],
      errors: []
    )
    // Encode on the main actor: the handler runs off it and these DTOs'
    // Codable conformances are main-actor-isolated in the app target.
    let expectedData = try JSONEncoder().encode(expected)

    session.handler = { request in
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.url?.path, "/v1/brokers/import/csv")
      XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "provider" })?.value, "generic")
      XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "portfolioListId" })?.value, "portfolio-1")
      let contentType = request.value(forHTTPHeaderField: "Content-Type")
      XCTAssertNotNil(contentType)
      XCTAssertTrue(contentType?.starts(with: "multipart/form-data; boundary=") == true)
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-123")
      let bodyString = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
      XCTAssertTrue(bodyString.contains("name=\"provider\""))
      XCTAssertTrue(bodyString.contains("generic"))
      XCTAssertTrue(bodyString.contains("name=\"file\"; filename=\"portfolio-import.csv\""))
      XCTAssertTrue(bodyString.contains("Content-Type: text/csv"))
      XCTAssertTrue(bodyString.contains("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding"))

      let response = try XCTUnwrap(
        HTTPURLResponse(
          url: try XCTUnwrap(request.url),
          statusCode: 200,
          httpVersion: nil,
          headerFields: nil
        )
      )
      return (expectedData, response)
    }

    let response = try await client.previewCsvImport(
      provider: "generic",
      portfolioListId: "portfolio-1",
      csvData: Data("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding".utf8)
    )

    XCTAssertEqual(response, expected)
  }

  func testCommitCsvImport_UsesMultipartRequestAndProviderQuery() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )

    let expected = CsvImportCommitResponse(
      provider: "generic",
      inserted: [.init(id: "stock-1", symbol: "AAPL", shares: 10, buyPrice: 120, buyDate: "2026-01-10", notes: nil, createdAt: "2026-01-10T00:00:00Z")],
      updated: [],
      errors: []
    )
    // Encode on the main actor: the handler runs off it and these DTOs'
    // Codable conformances are main-actor-isolated in the app target.
    let expectedData = try JSONEncoder().encode(expected)

    session.handler = { request in
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.url?.path, "/v1/brokers/import/csv/commit")
      XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "provider" })?.value, "generic")
      XCTAssertEqual(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "portfolioListId" })?.value, "portfolio-1")
      let contentType = request.value(forHTTPHeaderField: "Content-Type")
      XCTAssertNotNil(contentType)
      XCTAssertTrue(contentType?.starts(with: "multipart/form-data; boundary=") == true)
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-123")
      let bodyString = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
      XCTAssertTrue(bodyString.contains("name=\"provider\""))
      XCTAssertTrue(bodyString.contains("generic"))
      XCTAssertTrue(bodyString.contains("name=\"file\"; filename=\"portfolio-import.csv\""))
      XCTAssertTrue(bodyString.contains("Content-Type: text/csv"))
      XCTAssertTrue(bodyString.contains("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding"))

      let response = try XCTUnwrap(
        HTTPURLResponse(
          url: try XCTUnwrap(request.url),
          statusCode: 200,
          httpVersion: nil,
          headerFields: nil
        )
      )
      return (expectedData, response)
    }

    let response = try await client.commitCsvImport(
      provider: "generic",
      portfolioListId: "portfolio-1",
      csvData: Data("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding".utf8)
    )

    XCTAssertEqual(response, expected)
  }

  func testCommitCsvImport_ConfirmMergeQueryOnlyWhenTrue() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )
    let body = try JSONEncoder().encode(
      CsvImportCommitResponse(provider: "generic", inserted: [], updated: [], errors: [])
    )
    final class Seen: @unchecked Sendable { var values: [String?] = [] }
    let seen = Seen()
    session.handler = { request in
      let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems
      seen.values.append(items?.first(where: { $0.name == "confirmMergeExisting" })?.value)
      let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
      return (body, response)
    }
    let csv = Data("symbol\nAAPL".utf8)
    _ = try await client.commitCsvImport(provider: "generic", portfolioListId: nil, csvData: csv, confirmMergeExisting: false)
    _ = try await client.commitCsvImport(provider: "generic", portfolioListId: nil, csvData: csv, confirmMergeExisting: true)
    XCTAssertEqual(seen.values, [nil, "true"])
  }

  func testCommitCsvImport_409SurfacesAsConflict() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )
    session.handler = { request in
      let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 409, httpVersion: nil, headerFields: nil))
      return (Data(#"{"message":"Confirm the import to replace them."}"#.utf8), response)
    }
    do {
      _ = try await client.commitCsvImport(provider: "generic", portfolioListId: nil, csvData: Data(), confirmMergeExisting: false)
      XCTFail("expected a conflict")
    } catch let error as BrokerHTTPClient.Error {
      XCTAssertEqual(error.statusCode, 409)
      XCTAssertTrue(error.isConflict)
    }
  }

  func testPreviewCsvImport_DecodesEnvelopedResponse() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )

    let expected = CsvImportPreviewResponse(
      provider: "generic",
      items: [.init(line: 2, symbol: "AAPL", shares: 10, buyPrice: 120, buyDate: "2026-01-10", notes: "core holding")],
      errors: []
    )
    // Encode on the main actor: the handler runs off it and these DTOs'
    // Codable conformances are main-actor-isolated in the app target.
    let expectedData = try JSONEncoder().encode(expected)

    session.handler = { request in
      XCTAssertEqual(request.url?.path, "/v1/brokers/import/csv")
      let response = try XCTUnwrap(
        HTTPURLResponse(
          url: try XCTUnwrap(request.url),
          statusCode: 200,
          httpVersion: nil,
          headerFields: nil
        )
      )
      let envelope = APIEnvelope(success: true, data: expected, message: nil)
      return (try JSONEncoder().encode(envelope), response)
    }

    let response = try await client.previewCsvImport(
      provider: "generic",
      portfolioListId: nil,
      csvData: Data("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding".utf8)
    )

    XCTAssertEqual(response, expected)
  }

  func testCommitCsvImport_DecodesEnvelopedResponse() async throws {
    let session = SessionMock()
    let client = BrokerHTTPClient(
      baseURL: URL(string: "https://api.example.com")!,
      session: session,
      authTokenProvider: { "token-123" }
    )

    let expected = CsvImportCommitResponse(
      provider: "generic",
      inserted: [],
      updated: [],
      errors: [],
      importedLotsCount: 1
    )
    // Encode on the main actor: the handler runs off it and these DTOs'
    // Codable conformances are main-actor-isolated in the app target.
    let expectedData = try JSONEncoder().encode(expected)

    session.handler = { request in
      XCTAssertEqual(request.url?.path, "/v1/brokers/import/csv/commit")
      let response = try XCTUnwrap(
        HTTPURLResponse(
          url: try XCTUnwrap(request.url),
          statusCode: 200,
          httpVersion: nil,
          headerFields: nil
        )
      )
      let envelope = APIEnvelope(success: true, data: expected, message: nil)
      return (try JSONEncoder().encode(envelope), response)
    }

    let response = try await client.commitCsvImport(
      provider: "generic",
      portfolioListId: nil,
      csvData: Data("symbol,shares,buy_price,buy_date,notes\nAAPL,10,120,2026-01-10,core holding".utf8)
    )

    XCTAssertEqual(response, expected)
  }

  func testPreviewCsvImport_WhenUnauthorized_RefreshesAndRetries() async throws {
    let session = SessionMock()
    let authSessionManager = AuthSessionManagerMock()
    authSessionManager.validAccessTokenResult = .success("expired-token")
    authSessionManager.refreshAccessTokenResult = .success("fresh-token")

    let service = BrokerService(
      environmentManager: AppEnvironmentManager(),
      authSessionManager: authSessionManager,
      session: session
    )

    nonisolated(unsafe) var requestCount = 0
    session.handler = { request in
      requestCount += 1
      if requestCount == 1 {
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer expired-token")
        let response = try XCTUnwrap(
          HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 401, httpVersion: nil, headerFields: nil)
        )
        return (#"{"error":"expired"}"#.data(using: .utf8) ?? Data(), response)
      }

      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fresh-token")
      let payload = CsvImportPreviewResponse(provider: "ibkr", items: [], errors: [])
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
      )
      return (try JSONEncoder().encode(payload), response)
    }

    let response = try await service.previewCsvImport(
      provider: "ibkr",
      portfolioListId: nil,
      csvData: Data("symbol\nAAPL".utf8)
    )
    XCTAssertEqual(response.provider, "ibkr")
    XCTAssertEqual(requestCount, 2)
    XCTAssertEqual(authSessionManager.validAccessTokenCalls, 1)
    XCTAssertEqual(authSessionManager.refreshAccessTokenCalls, 1)
    XCTAssertEqual(authSessionManager.invalidateSessionCalls, 0)
  }

  func testCommitCsvImport_WhenRetryIsUnauthorized_InvalidatesSession() async throws {
    let session = SessionMock()
    let authSessionManager = AuthSessionManagerMock()
    authSessionManager.validAccessTokenResult = .success("expired-token")
    authSessionManager.refreshAccessTokenResult = .success("fresh-token")

    let service = BrokerService(
      environmentManager: AppEnvironmentManager(),
      authSessionManager: authSessionManager,
      session: session
    )

    session.handler = { request in
      let status = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 401, httpVersion: nil, headerFields: nil)
      )
      if request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-token" {
        return (#"{"error":"retry unauthorized"}"#.data(using: .utf8) ?? Data(), status)
      }
      return (#"{"error":"expired"}"#.data(using: .utf8) ?? Data(), status)
    }

    do {
      _ = try await service.commitCsvImport(
        provider: "ibkr",
        portfolioListId: nil,
        csvData: Data("symbol\nAAPL".utf8)
      )
      XCTFail("Expected unauthorized error")
    } catch let error as BrokerHTTPClient.Error {
      XCTAssertEqual(error, .unauthorized("retry unauthorized"))
    } catch {
      XCTFail("Unexpected error: \(error)")
    }

    XCTAssertEqual(authSessionManager.refreshAccessTokenCalls, 1)
    XCTAssertEqual(authSessionManager.invalidateSessionCalls, 1)
  }
}
