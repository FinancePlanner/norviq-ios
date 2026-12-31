import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// `clearCache` is what the app calls when a session ends.
@MainActor
final class BillingSessionEndTests: XCTestCase {
  private static let pendingSync = "billing.pending_backend_sync"
  private static let isPro = "billing.is_pro"

  /// Answers once `isHolding` is false.
  @MainActor
  private final class HeldNetwork: HTTPClientSession {
    nonisolated deinit {}

    var isHolding = true
    var status = 200
    private(set) var paths: [String] = []

    @MainActor
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      let url = try XCTUnwrap(request.url)
      paths.append(url.path)
      while isHolding { await Task.yield() }
      let pro = BillingContextResponse(
        plan: "pro_yearly", entitlementLevel: "pro_yearly", isPremium: true, subscription: nil,
        features: [], usage: [], generatedAt: Date(timeIntervalSince1970: 1_800_000_000)
      )
      let body = status == 200 ? try JSONEncoder.stockPlanShared.encode(pro) : Data()
      return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
  }

  nonisolated private final class InMemorySecureStore: SecureStringStoring, @unchecked Sendable {
    private var values: [String: String] = [:]

    func string(for key: String) throws -> String? { values[key] }
    func setString(_ value: String, for key: String) throws { values[key] = value }
    func removeValue(for key: String) throws { values.removeValue(forKey: key) }
  }

  private let network = HeldNetwork()

  override func tearDown() async throws {
    UserDefaults.standard.removeObject(forKey: Self.pendingSync)
    try makeBilling().clearCache()
  }

  /// With a signed-in user, and without a RevenueCat key.
  private func makeBilling() throws -> BillingManager {
    let suite = "BillingSessionEndTests"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let store = UserDefaultsAuthSessionStore(defaults: defaults, secureStore: InMemorySecureStore())
    store.setAuthToken("opaque-token")
    store.setCurrentUserID("user-1")
    let environment = AppEnvironmentManager()
    let network = network
    let billing = BillingManager(
      environmentManager: environment,
      authSessionManager: AuthSessionManager(
        authService: AuthService(environmentManager: environment, session: network), sessionStore: store
      ),
      sessionStore: store,
      billingClientFactory: { baseURL, token in
        BillingHTTPClient(baseURL: baseURL, session: network, authTokenProvider: { token })
      },
      revenueCatAPIKeyProvider: { nil }
    )
    billing.clearCache()
    return billing
  }

  private func waitForRequest(line: UInt = #line) async {
    for _ in 0..<200 where network.paths.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    XCTAssertEqual(network.paths.count, 1, line: line)
  }

  func testTheAnswerOfARunningSessionIsApplied() async throws {
    let billing = try makeBilling()
    network.isHolding = false
    await billing.refreshBillingContext()
    XCTAssertEqual(billing.context?.plan, "pro_yearly")
    XCTAssertTrue(UserDefaults.standard.bool(forKey: Self.isPro))

    network.status = 503
    await billing.refreshBillingContext()
    XCTAssertNotNil(billing.errorMessage)
    XCTAssertEqual(billing.context?.plan, "pro_yearly")
  }

  func testAnAnswerAfterTheSessionEndedIsNotApplied() async throws {
    let billing = try makeBilling()
    let refresh = Task { await billing.refreshBillingContext() }
    await waitForRequest()

    billing.clearCache()
    network.isHolding = false
    await refresh.value

    XCTAssertNil(billing.context)
    XCTAssertNil(UserDefaults.standard.object(forKey: Self.isPro))
    XCTAssertNil(billing.errorMessage)
  }

  func testTheNextUserStartsWithNoErrorAndNothingUnderWay() throws {
    let billing = try makeBilling()
    billing.errorMessage = "The purchase failed."
    billing.isPurchasing = true
    billing.isRestoring = true

    billing.clearCache()

    XCTAssertNil(billing.errorMessage)
    XCTAssertFalse(billing.isPurchasing)
    XCTAssertFalse(billing.isRestoring)
  }

  func testAnErrorAfterTheSessionEndedIsNotShown() async throws {
    let billing = try makeBilling()
    let refresh = Task { await billing.refreshBillingContext() }
    await waitForRequest()

    billing.clearCache()
    network.status = 503
    network.isHolding = false
    await refresh.value

    XCTAssertNil(billing.errorMessage)
  }

  /// A purchase that has not reached the backend yet is sent again.
  func testAPendingPurchaseOfTheCurrentUserIsSynced() async throws {
    let billing = try makeBilling()
    UserDefaults.standard.set(true, forKey: Self.pendingSync)
    network.isHolding = false

    await billing.reconcilePendingBackendSyncIfNeeded()

    XCTAssertEqual(network.paths, ["/v1/billing/restore"])
    XCTAssertEqual(billing.context?.plan, "pro_yearly")
    XCTAssertFalse(UserDefaults.standard.bool(forKey: Self.pendingSync))
  }

  func testASyncOfAnEndedSessionLeavesTheNextOneAlone() async throws {
    for status in [200, 503] {
      let billing = try makeBilling()
      let before = network.paths.count
      network.isHolding = true
      network.status = status
      UserDefaults.standard.set(true, forKey: Self.pendingSync)
      let sync = Task { await billing.reconcilePendingBackendSyncIfNeeded() }
      for _ in 0..<200 where network.paths.count == before { try? await Task.sleep(for: .milliseconds(10)) }

      billing.clearCache()
      // The next user has a purchase of their own waiting.
      UserDefaults.standard.set(true, forKey: Self.pendingSync)
      network.isHolding = false
      await sync.value

      XCTAssertEqual(network.paths.count, before + 1, "\(status): it was sent again for the next user")
      XCTAssertNil(billing.context, "\(status)")
      XCTAssertNil(UserDefaults.standard.object(forKey: Self.isPro), "\(status)")
      XCTAssertTrue(UserDefaults.standard.bool(forKey: Self.pendingSync), "\(status)")
    }
  }
}
