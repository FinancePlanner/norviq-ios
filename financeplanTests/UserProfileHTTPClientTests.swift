import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class UserProfileHTTPClientTests: XCTestCase {
  private final class SessionMock: UserProfileURLSessionProtocol, @unchecked Sendable {
    var handler: ((URLRequest) throws -> (Data, URLResponse))?

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      guard let handler else {
        fatalError("SessionMock.handler must be configured before use")
      }
      return try handler(request)
    }
  }

  func testFetchProfile_SendsAuthHeaderAndDecodesResponse() async throws {
    let session = SessionMock()
    let baseURL = try XCTUnwrap(URL(string: "https://api.example.com"))
    let expectedProfile = StockPlanShared.UserProfile(
      id: "user-123",
      email: "user@example.com",
      bio: "Hello",
      avatarURL: URL(string: "https://cdn.example.com/avatar.png"),
      bannerAvatarURL: URL(string: "https://cdn.example.com/banner.png"),
      username: "user123"
    )
    let expectedResponse = GetUserProfileResponse(userProfile: expectedProfile)

    session.handler = { request in
      XCTAssertEqual(request.httpMethod, "GET")
      XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/users")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-123")
      XCTAssertNil(request.httpBody)

      let data = try JSONEncoder().encode(expectedResponse)
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
      )
      return (data, response)
    }

    let client = UserProfileHTTPClient(
      baseURL: baseURL,
      session: session,
      authTokenProvider: { "token-123" }
    )
    let response = try await client.fetchProfile(GetUserProfileRequest(id: "user-123"))

    XCTAssertEqual(response, expectedResponse)
  }

  func testUpdateProfile_EncodesSharedRequestAndDecodesEnvelope() async throws {
    let session = SessionMock()
    let baseURL = try XCTUnwrap(URL(string: "https://api.example.com"))
    let profile = StockPlanShared.UserProfile(
      id: "user-123",
      email: "user@example.com",
      bio: "Updated bio",
      avatarURL: nil,
      bannerAvatarURL: nil,
      username: "updated_user"
    )
    let requestDTO = UpdateUserProfileRequest(userProfile: profile)
    let expectedResponse = UpdateUserProfileResponse(userProfile: profile)

    session.handler = { request in
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/users")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-123")

      let body = try XCTUnwrap(request.httpBody)
      let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
      let userProfileJSON = try XCTUnwrap(json["user_profile"] as? [String: Any])

      XCTAssertEqual(userProfileJSON["id"] as? String, "user-123")
      XCTAssertEqual(userProfileJSON["email"] as? String, "user@example.com")
      XCTAssertEqual(userProfileJSON["username"] as? String, "updated_user")
      XCTAssertNil(json["userProfile"])
      XCTAssertNil(userProfileJSON["first_name"])
      XCTAssertNil(userProfileJSON["last_name"])
      XCTAssertNil(userProfileJSON["firstName"])
      XCTAssertNil(userProfileJSON["lastName"])

      let decoded = try JSONDecoder.stockPlanShared.decode(UpdateUserProfileRequest.self, from: body)
      XCTAssertEqual(decoded, requestDTO)

      let data = try JSONEncoder().encode(
        APIEnvelope(success: true, data: expectedResponse, message: nil)
      )
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)
      )
      return (data, response)
    }

    let client = UserProfileHTTPClient(
      baseURL: baseURL,
      session: session,
      authTokenProvider: { "token-123" }
    )
    let response = try await client.updateProfile(requestDTO)

    XCTAssertEqual(response, expectedResponse)
  }

  func testDeleteProfile_WhenServerReturnsAPIError_ThrowsAPIError() async throws {
    let session = SessionMock()
    let baseURL = try XCTUnwrap(URL(string: "https://api.example.com"))

    session.handler = { request in
      XCTAssertEqual(request.httpMethod, "DELETE")
      XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/users")

      let data = #"{"error":"Profile not found"}"#.data(using: .utf8) ?? Data()
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 404, httpVersion: nil, headerFields: nil)
      )
      return (data, response)
    }

    let client = UserProfileHTTPClient(baseURL: baseURL, session: session)

    do {
      _ = try await client.deleteProfile(DeleteUserProfileRequest(id: "missing-user"))
      XCTFail("Expected API error")
    } catch let error as UserProfileHTTPClient.Error {
      XCTAssertEqual(error, .api("Profile not found"))
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  private final class AuthSessionMock: AuthSessionManaging, @unchecked Sendable {
    var invalidateCalls = 0
    var refreshCalls = 0
    func restoreSessionIfNeeded() async -> Bool { true }
    func validAccessToken() async throws -> String? { "expired-token" }
    func refreshAccessToken(rejected _: String) async throws -> String? {
      refreshCalls += 1
      return "fresh-token"
    }
    func logout() async {}
    func invalidateSession() async { invalidateCalls += 1 }
  }

  /// Expired token, then a wrong current password on the retry: the user must
  /// see "incorrect password", not be signed out.
  func testUpdateEmail_WrongPasswordAfterTokenRefresh_DoesNotInvalidateSession() async throws {
    let session = SessionMock()
    var calls = 0
    session.handler = { request in
      calls += 1
      let isRetry = request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-token"
      let body = isRetry
        ? #"{"error":true,"reason":"Invalid current password"}"#
        : #"{"error":true,"reason":"Unauthorized"}"#
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 401, httpVersion: nil, headerFields: nil)
      )
      return (Data(body.utf8), response)
    }
    let auth = AuthSessionMock()
    let environment = AppEnvironmentManager()
    let service = UserProfileHTTPService(environmentManager: environment, session: session, authSessionManager: auth)

    do {
      _ = try await service.updateEmail("new@example.com", currentPassword: "wrong")
      XCTFail("Expected a wrong-password error")
    } catch let error as EmailChangeError {
      XCTAssertEqual(error, .wrongPassword)
    }
    XCTAssertEqual(auth.refreshCalls, 1)
    XCTAssertEqual(auth.invalidateCalls, 0)
    XCTAssertEqual(calls, 2)
  }

  func testUpdatePassword_InvalidCurrentPassword_MapsToReadableError() async throws {
    let session = SessionMock()
    session.handler = { request in
      let response = try XCTUnwrap(
        HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 400, httpVersion: nil, headerFields: nil)
      )
      return (Data(#"{"error":true,"reason":"INVALID_CURRENT_PASSWORD"}"#.utf8), response)
    }
    let auth = AuthSessionMock()
    let service = UserProfileHTTPService(environmentManager: AppEnvironmentManager(), session: session, authSessionManager: auth)

    do {
      try await service.updatePassword(current: "wrong", new: "NewPassword123")
      XCTFail("Expected a wrong-password error")
    } catch let error as PasswordChangeError {
      XCTAssertEqual(error, .wrongPassword)
    }
    XCTAssertEqual(auth.invalidateCalls, 0)
  }
}
