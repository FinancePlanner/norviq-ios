import Foundation
import PostHog
import RevenueCat
import StockPlanShared
import XCTest
@testable import financeplan

/// Payments, with RevenueCat and the server both answered here.
@MainActor
final class BillingPurchaseTests: XCTestCase {
  private static let pendingSync = "billing.pending_backend_sync"

  private enum PurchaseAnswer {
    case paid(active: Bool)
    case cancelled
    case fails(any Error)
  }

  @MainActor
  private final class RevenueCatStub: RevenueCatClient {
    nonisolated deinit {}

    var appUserID = "$RCAnonymousID:0123"
    var isAnonymous: Bool { appUserID.hasPrefix("$RCAnonymousID:") }
    /// What RevenueCat says about the user's Pro. After a payment only the buyer has it.
    var isActive = false
    /// Nil for a purchase without an end.
    var endsAt: Date? = Date(timeIntervalSinceNow: 3600)
    var purchaseAnswer = PurchaseAnswer.paid(active: true)
    var logInFails = false
    var fetchFails = false
    /// RevenueCat's server is down, and the SDK answers from the purchases on the phone.
    var isComputedOnDevice = false
    var unfinished: [UnfinishedPurchase] = []
    /// What the store lists from the next payment on.
    var charged: UnfinishedPurchase?
    /// Instead of what `isActive` and `endsAt` say.
    var answer: CustomerInfo?
    var holdsLogIn = false
    var holdsPurchase = false
    /// The user at the end of the payment: the SDK reads it again to send the receipt.
    private(set) var paidFor: String?
    private(set) var calls: [String] = []
    private(set) var fetches = 0

    func configure(apiKey: String, appUserID: String?) {
      if let appUserID { self.appUserID = appUserID }
    }

    func logIn(_ userID: String) async throws -> CustomerInfo {
      calls.append("logIn \(userID)")
      while holdsLogIn { await Task.yield() }
      if logInFails { throw URLError(.notConnectedToInternet) }
      appUserID = userID
      return info
    }

    func fetchCustomerInfo() async throws -> CustomerInfo {
      fetches += 1
      if fetchFails { throw URLError(.timedOut) }
      return info
    }

    func unfinishedPurchases() async -> [UnfinishedPurchase] { unfinished }

    func offerings() async throws -> Offerings { throw URLError(.notConnectedToInternet) }

    func purchase(_ package: Package) async throws -> (customerInfo: CustomerInfo, userCancelled: Bool) {
      calls.append("purchase \(appUserID)")
      while holdsPurchase { await Task.yield() }
      if let charged { unfinished.append(charged) }
      switch purchaseAnswer {
      case let .paid(active):
        isActive = active
        paidFor = appUserID
        return (info, false)
      case .cancelled:
        return (info, true)
      case let .fails(error):
        throw error
      }
    }

    func restorePurchases() async throws -> CustomerInfo {
      calls.append("restore \(appUserID)")
      return info
    }

    private var info: CustomerInfo {
      if let answer { return answer }
      let isActive = isActive && (paidFor == nil || paidFor == appUserID)
      let pro = EntitlementInfo(
        identifier: "pro_access", isActive: isActive, willRenew: isActive, periodType: .normal, expirationDate: endsAt,
        store: .appStore, productIdentifier: "pro_yearly", isSandbox: true, ownershipType: .purchased
      )
      return CustomerInfo(
        entitlements: EntitlementInfos(
          entitlements: ["pro_access": pro], verification: isComputedOnDevice ? .verifiedOnDevice : .verified
        ),
        requestDate: Date(), firstSeen: Date(), originalAppUserId: appUserID
      )
    }
  }

  @MainActor
  private final class ServerStub: HTTPClientSession {
    nonisolated deinit {}

    var isDown = false
    /// What `GET /v1/billing/me` and the sync answer.
    var contextIsPro = false
    var syncIsPro = true
    /// Both answer with a free trial, which is Pro too.
    var isTrial = false
    var holdsContext = false
    /// The number of the sync that waits.
    var heldSync: Int?
    private(set) var syncs = 0
    private(set) var contexts = 0

    @MainActor
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      let url = try XCTUnwrap(request.url)
      let isSync = url.path == "/v1/billing/restore"
      if isSync { syncs += 1 } else { contexts += 1 }
      let number = syncs
      while isSync ? heldSync == number : holdsContext { await Task.yield() }
      if isDown { throw URLError(.cannotConnectToHost) }
      let context = isTrial
        ? BillingPurchaseTests.context(isPro: true, level: "temporary")
        : BillingPurchaseTests.context(isPro: isSync ? syncIsPro : contextIsPro)
      let body = try JSONEncoder.stockPlanShared.encode(context)
      return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
  }

  nonisolated private final class InMemorySecureStore: SecureStringStoring, @unchecked Sendable {
    private var values: [String: String] = [:]

    func string(for key: String) throws -> String? { values[key] }
    func setString(_ value: String, for key: String) throws { values[key] = value }
    func removeValue(for key: String) throws { values.removeValue(forKey: key) }
  }

  private let revenueCat = RevenueCatStub()
  private let server = ServerStub()
  private var store: UserDefaultsAuthSessionStore!
  private var now = Date()

  override func setUp() async throws {
    // All test objects are made at the start of the run, minutes before the last test on a slow machine.
    now = Date()
    // These purchases are not to be counted.
    PostHogSDK.shared.close()
    // The app that hosts the tests finds nobody signed in at its launch, and clears what is stored
    // about billing. That must not happen during a test.
    for _ in 0..<500 where SignInCounter.shared.current == 0 { try await Task.sleep(for: .milliseconds(10)) }
    // XCTest creates every test before it runs the first one, so the clock can be minutes old by now.
    now = Date()
    let suite = "BillingPurchaseTests"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    store = UserDefaultsAuthSessionStore(defaults: defaults, secureStore: InMemorySecureStore())
    store.setAuthToken("opaque-token")
    store.setCurrentUserID("USER-1")
    makeBilling().clearCache()
  }

  override func tearDown() async throws {
    makeBilling().clearCache()
  }

  private func makeBilling(loginTimeLimit: Duration = .seconds(15)) -> BillingManager {
    let environment = AppEnvironmentManager()
    let server = server
    return BillingManager(
      environmentManager: environment,
      authSessionManager: AuthSessionManager(
        authService: AuthService(environmentManager: environment, session: server), sessionStore: store
      ),
      sessionStore: store,
      billingClientFactory: { baseURL, token in
        BillingHTTPClient(baseURL: baseURL, session: server, authTokenProvider: { token })
      },
      revenueCatAPIKeyProvider: { "test-key" },
      revenueCat: revenueCat,
      loginTimeLimit: loginTimeLimit,
      syncRetryDelay: 0.01,
      now: { [weak self] in self?.now ?? Date() }
    )
  }

  /// `userID` is signed in, on the paywall, with a free context loaded.
  private func makeBillingOnPaywall(
    userID: String = "USER-1", loginTimeLimit: Duration = .seconds(15)
  ) -> BillingManager {
    let billing = makeBilling(loginTimeLimit: loginTimeLimit)
    store.setCurrentUserID(userID)
    billing.configureRevenueCat(userID: userID)
    billing.packages = [Self.package("pro_yearly")]
    billing.context = Self.context(isPro: false)
    return billing
  }

  private static func package(_ productID: String) -> Package {
    let product = TestStoreProduct(
      localizedTitle: "Annual", price: 50, localizedPriceString: "$50.00", productIdentifier: productID,
      productType: .autoRenewableSubscription, localizedDescription: "Annual"
    )
    return Package(
      identifier: productID, packageType: .annual, storeProduct: product.toStoreProduct(),
      offeringIdentifier: "default", webCheckoutUrl: nil
    )
  }

  private static func context(isPro: Bool, level: String = "pro_yearly") -> BillingContextResponse {
    BillingContextResponse(
      plan: isPro ? level : "free", entitlementLevel: isPro ? level : "free", isPremium: isPro,
      subscription: nil,
      features: [
        BillingFeatureDTO(
          key: "ai_insights", title: "Insights", available: isPro, requiredPlan: "pro", reason: nil,
          limit: nil, used: nil, remaining: nil
        )
      ],
      usage: [], generatedAt: Date(timeIntervalSince1970: 1_800_000_000)
    )
  }

  private var isPending: Bool { UserDefaults.standard.bool(forKey: Self.pendingSync) }

  private func wait(line: UInt = #line, until condition: @MainActor () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition(), "it did not happen", line: line)
  }

  // MARK: - A paid purchase counts

  func testAPaidPurchaseIsSyncedOnce() async {
    let billing = makeBillingOnPaywall()

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertTrue(bought)
    XCTAssertTrue(billing.isPro)
    XCTAssertNil(billing.errorMessage)
    XCTAssertEqual(server.syncs, 1)
    XCTAssertFalse(isPending)
    XCTAssertEqual(revenueCat.calls, ["purchase USER-1"])
  }

  func testAPaidPurchaseCountsWhenTheServerIsDown() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertTrue(bought)
    XCTAssertTrue(billing.isPro)
    XCTAssertEqual(billing.context?.isPremium, true)
    XCTAssertTrue(billing.isFeatureAvailable("ai_insights"), "the free context's locks are gone too")
    XCTAssertNil(billing.errorMessage)
    XCTAssertEqual(server.syncs, 3, "one sync with its retries")
    XCTAssertTrue(isPending)
  }

  func testACancelledPurchaseIsNotAnError() async {
    let billing = makeBillingOnPaywall()
    // The SDK reports it as an error when it has no customer to return with it.
    let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseCancelledError.rawValue)
    for answer in [PurchaseAnswer.cancelled, .fails(error)] {
      revenueCat.purchaseAnswer = answer

      let bought = await billing.purchaseSelectedPackage()

      XCTAssertFalse(bought)
      XCTAssertFalse(billing.isPro)
      XCTAssertNil(billing.errorMessage)
      XCTAssertEqual(server.syncs, 0)
      XCTAssertFalse(isPending)
    }
  }

  func testAPurchaseWithoutAnActiveEntitlementIsNotPro() async {
    let billing = makeBillingOnPaywall()
    revenueCat.purchaseAnswer = .paid(active: false)

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertFalse(bought)
    XCTAssertFalse(billing.isPro)
    XCTAssertEqual(billing.errorMessage, "No active purchases found for this account.")
    XCTAssertTrue(isPending, "the next foreground asks the server")
  }

  func testAPurchaseThatWaitsForApprovalIsNotPro() async {
    let billing = makeBillingOnPaywall()
    revenueCat.purchaseAnswer = .fails(ErrorCode.paymentPendingError)

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertFalse(bought)
    XCTAssertFalse(billing.isPro)
    XCTAssertNotNil(billing.errorMessage)
  }

  func testAPendingPurchaseSurvivesAFreeContextUntilTheServerHasIt() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()

    // The server is back, and has not heard of the purchase.
    server.isDown = false
    server.syncIsPro = false
    await billing.refreshBillingContext()
    XCTAssertTrue(billing.isPro)
    await billing.reconcilePendingBackendSyncIfNeeded()
    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(isPending)

    server.syncIsPro = true
    await billing.reconcilePendingBackendSyncIfNeeded()
    XCTAssertTrue(billing.isPro)
    XCTAssertFalse(isPending)

    // From here on a free answer is the truth, whatever RevenueCat says.
    await billing.refreshBillingContext()
    XCTAssertFalse(billing.isPro)
  }

  func testAPendingPurchaseSurvivesARestart() async {
    server.isDown = true
    _ = await makeBillingOnPaywall().purchaseSelectedPackage()
    server.isDown = false

    let billing = makeBilling()
    billing.configureRevenueCat(userID: "USER-1")
    XCTAssertTrue(billing.isPro)
    await billing.refreshBillingContext()
    XCTAssertTrue(billing.isPro)
  }

  func testAPendingPurchaseEndsWithTheEntitlement() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()
    server.isDown = false
    server.syncIsPro = false

    // Expired or refunded.
    revenueCat.isActive = false
    await billing.refreshBillingContext()
    XCTAssertFalse(billing.isPro)
    await billing.reconcilePendingBackendSyncIfNeeded()
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  /// The app asks for the context whenever it becomes active, also when the payment sheet closes.
  func testAnAnswerAskedForBeforeThePaymentDoesNotReplaceIt() async {
    let billing = makeBillingOnPaywall()
    server.holdsContext = true
    let refresh = Task { await billing.refreshBillingContext() }
    await wait { server.contexts == 1 }

    let bought = await billing.purchaseSelectedPackage()
    XCTAssertTrue(bought)
    XCTAssertFalse(isPending)
    server.holdsContext = false
    await refresh.value

    XCTAssertTrue(billing.isPro)
  }

  func testARestoredPurchaseCountsWhenTheServerIsDown() async {
    let billing = makeBillingOnPaywall()
    revenueCat.isActive = true
    server.isDown = true

    await billing.restorePurchases()

    XCTAssertTrue(billing.isPro)
    XCTAssertNil(billing.errorMessage)
    XCTAssertTrue(isPending)
  }

  func testARestoreWithoutPurchasesStaysFree() async {
    let billing = makeBillingOnPaywall()
    server.syncIsPro = false

    await billing.restorePurchases()

    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
    XCTAssertEqual(server.syncs, 1)
  }

  func testARestoreThatFindsNothingEndsAPendingPurchase() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()

    revenueCat.isActive = false
    await billing.restorePurchases()

    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  // MARK: - Paid, and RevenueCat could not be reached

  private static let buyer = "1B4E28BA-2FA1-11D2-883F-0016D3CCA427"
  private static let networkError = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.networkError.rawValue)

  private func unfinished(
    _ productID: String = "pro_yearly", token: String? = buyer, expiresIn: TimeInterval? = 3600
  ) -> UnfinishedPurchase {
    UnfinishedPurchase(
      productID: productID, appAccountToken: token.flatMap(UUID.init(uuidString:)),
      expirationDate: expiresIn.map { Date(timeIntervalSinceNow: $0) }
    )
  }

  /// The store has taken the payment, and the connection drops before RevenueCat hears of it.
  private func makeBillingAfterAChargeWithoutRevenueCat() async -> BillingManager {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.purchaseAnswer = .fails(Self.networkError)
    revenueCat.unfinished = [unfinished()]
    let bought = await billing.purchaseSelectedPackage()
    XCTAssertTrue(bought)
    return billing
  }

  func testAChargeCountsWhenRevenueCatCannotBeReached() async {
    let billing = await makeBillingAfterAChargeWithoutRevenueCat()
    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(billing.isFeatureAvailable("ai_insights"))
    XCTAssertNil(billing.errorMessage)
    XCTAssertTrue(isPending)

    // Neither the server's free answer nor a RevenueCat that still lacks the payment ends it.
    server.syncIsPro = false
    for fetchFails in [true, false] {
      revenueCat.fetchFails = fetchFails
      await billing.reconcilePendingBackendSyncIfNeeded()
      await billing.refreshBillingContext()
      XCTAssertTrue(billing.isPro)
      XCTAssertTrue(isPending)
    }

    // The SDK has sent it.
    revenueCat.unfinished = []
    revenueCat.isActive = true
    server.syncIsPro = true
    await billing.reconcilePendingBackendSyncIfNeeded()
    XCTAssertTrue(billing.isPro)
    XCTAssertFalse(isPending)
  }

  func testAChargeEndsWhenRevenueCatSaysThatNothingIsActive() async {
    _ = await makeBillingAfterAChargeWithoutRevenueCat()
    revenueCat.unfinished = []
    server.isDown = true

    // Also after a restart.
    let billing = makeBilling()
    billing.configureRevenueCat(userID: Self.buyer)
    XCTAssertTrue(billing.isPro)
    await billing.reconcilePendingBackendSyncIfNeeded()

    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  func testAnErrorWithoutAChargeOfThisUserIsAnError() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.purchaseAnswer = .fails(Self.networkError)
    let others = [
      unfinished("pro_monthly"),
      unfinished(token: "00000000-0000-0000-0000-000000000002"),
      unfinished(token: nil),
      unfinished(expiresIn: -60),
      unfinished(expiresIn: nil)
    ]
    for purchases in [[]] + others.map({ [$0] }) {
      revenueCat.unfinished = purchases

      let bought = await billing.purchaseSelectedPackage()

      XCTAssertFalse(bought)
      XCTAssertFalse(billing.isPro)
      XCTAssertNotNil(billing.errorMessage)
      XCTAssertFalse(isPending)
    }
  }

  func testAChargeDoesNotHideACancelOrAnApproval() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.unfinished = [unfinished()]
    for error in [ErrorCode.purchaseCancelledError, .paymentPendingError] {
      revenueCat.purchaseAnswer = .fails(error)

      let bought = await billing.purchaseSelectedPackage()

      XCTAssertFalse(bought)
      XCTAssertFalse(billing.isPro)
      XCTAssertEqual(billing.errorMessage == nil, error == .purchaseCancelledError)
      XCTAssertFalse(isPending)
    }
  }

  // MARK: - A tax pack was charged, and RevenueCat did not hear of it

  private static let pack = "norviq_tax_pack_2026"

  func testATaxPackChargeCountsWhenRevenueCatCannotBeReached() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.purchaseAnswer = .fails(Self.networkError)
    revenueCat.charged = unfinished(Self.pack, expiresIn: nil)

    let bought = await billing.purchaseTaxPack(Self.package(Self.pack))

    XCTAssertTrue(bought)
    XCTAssertNil(billing.errorMessage)
    XCTAssertFalse(billing.isPro, "a pack is not Pro")
    XCTAssertFalse(isPending)
    XCTAssertEqual(purchases, 1)
    // The SDK sends the payment again before it answers.
    await wait { revenueCat.fetches == 1 }
  }

  private var purchases: Int { revenueCat.calls.filter { $0.hasPrefix("purchase") }.count }

  /// RevenueCat has the payment, so the store does not list it any more. The server is still waiting.
  func testATaxPackThatWasPaidForIsNotBoughtAgain() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    let bought = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertTrue(bought)

    let isPaid = await billing.isTaxPackPaid(taxYear: 2026)
    XCTAssertTrue(isPaid)
    let isOtherYearPaid = await billing.isTaxPackPaid(taxYear: 2025)
    XCTAssertFalse(isOtherYearPaid)
    let boughtAgain = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertTrue(boughtAgain)
    XCTAssertEqual(purchases, 1)

    // The server has opened it. After a refund it is for sale again.
    billing.forgetTaxPack(taxYear: 2026)
    let isPaidAfterwards = await billing.isTaxPackPaid(taxYear: 2026)
    XCTAssertFalse(isPaidAfterwards)
    _ = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertEqual(purchases, 2)
  }

  /// The sheet is closed and opened again before the webhook has reached the server.
  func testTheTaxPackSheetKnowsAPaymentUntilTheServerHasIt() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    _ = await billing.purchaseTaxPack(Self.package(Self.pack))
    let service = FilingPackServiceMock()
    for (status, isAwaited) in [(403, true), (403, true), (409, false), (403, false)] {
      service.previewResult = .failure(TaxServiceError.http(statusCode: status, message: nil))
      let sheet = TaxFilingPackViewModel(service: service, billing: billing, taxYear: 2026, polls: 1)
      await sheet.open()
      XCTAssertEqual(sheet.isAwaitingPack, isAwaited)
    }
  }

  /// The payment of an earlier run of the app. RevenueCat gets it, and the server is still waiting.
  func testAnUnfinishedTaxPackIsNotBoughtAgain() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.unfinished = [unfinished(Self.pack, expiresIn: nil)]
    let bought = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertTrue(bought)

    revenueCat.unfinished = []
    let boughtAgain = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertTrue(boughtAgain)
    XCTAssertEqual(purchases, 0)
  }

  func testTheNextUserCanBuyTheSameTaxPack() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    _ = await billing.purchaseTaxPack(Self.package(Self.pack))

    billing.clearCache()
    store.setCurrentUserID("USER-2")
    let isPaid = await billing.isTaxPackPaid(taxYear: 2026)
    XCTAssertFalse(isPaid)
    let bought = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertTrue(bought)
    XCTAssertEqual(revenueCat.calls.suffix(2), ["logIn USER-2", "purchase USER-2"])
  }

  func testASecondTaxPackPurchaseDoesNotStartBesideTheFirst() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.holdsPurchase = true
    let first = Task { await billing.purchaseTaxPack(Self.package(Self.pack)) }
    await wait { purchases == 1 }

    let second = await billing.purchaseTaxPack(Self.package(Self.pack))
    XCTAssertFalse(second)
    XCTAssertTrue(billing.isPurchasing)

    revenueCat.holdsPurchase = false
    let bought = await first.value
    XCTAssertTrue(bought)
    XCTAssertFalse(billing.isPurchasing)
    XCTAssertEqual(purchases, 1)
  }

  /// A purchase that never ends does not hold up the next user for good.
  func testASignOutDuringATaxPackPurchaseBlocksNoPurchaseAfterIt() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.holdsPurchase = true
    let first = Task { await billing.purchaseTaxPack(Self.package(Self.pack)) }
    await wait { purchases == 1 }

    billing.clearCache()
    store.setCurrentUserID("USER-2")
    XCTAssertFalse(billing.isPurchasing)
    let second = Task { await billing.purchaseTaxPack(Self.package(Self.pack)) }
    await wait { billing.isPurchasing }
    revenueCat.holdsPurchase = false

    let boughtByTheFirst = await first.value
    XCTAssertFalse(boughtByTheFirst)
    let bought = await second.value
    XCTAssertTrue(bought)
    XCTAssertFalse(billing.isPurchasing)
    XCTAssertEqual(purchases, 2)
  }

  func testATaxPackErrorWithoutItsPaymentStaysAnError() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.purchaseAnswer = .fails(Self.networkError)
    let others = [
      unfinished("norviq_tax_pack_2025", expiresIn: nil),
      unfinished("pro_yearly"),
      unfinished(Self.pack, token: "00000000-0000-0000-0000-000000000002", expiresIn: nil),
      unfinished(Self.pack, token: nil, expiresIn: nil)
    ]
    for listed in [nil] + others.map(Optional.some) {
      revenueCat.unfinished = []
      revenueCat.charged = listed

      let bought = await billing.purchaseTaxPack(Self.package(Self.pack))
      let isPaid = await billing.isTaxPackPaid(taxYear: 2026)

      XCTAssertFalse(bought)
      XCTAssertFalse(isPaid)
      XCTAssertNotNil(billing.errorMessage)
    }
  }

  func testATaxPackChargeDoesNotHideACancelOrAnApproval() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.charged = unfinished(Self.pack, expiresIn: nil)
    for error in [ErrorCode.purchaseCancelledError, .paymentPendingError] {
      revenueCat.unfinished = []
      revenueCat.purchaseAnswer = .fails(error)

      let bought = await billing.purchaseTaxPack(Self.package(Self.pack))

      XCTAssertFalse(bought)
      XCTAssertEqual(billing.errorMessage == nil, error == .purchaseCancelledError)
    }
  }

  func testAnUnfinishedTaxPackIsKnownWhenTheSheetOpensAgain() async {
    revenueCat.unfinished = [unfinished(Self.pack, expiresIn: nil)]
    let billing = makeBillingOnPaywall(userID: Self.buyer)

    let isPaid = await billing.isTaxPackPaid(taxYear: 2026)
    XCTAssertTrue(isPaid)
    let isOtherYearPaid = await billing.isTaxPackPaid(taxYear: 2025)
    XCTAssertFalse(isOtherYearPaid)

    billing.clearCache()
    store.setCurrentUserID("00000000-0000-0000-0000-000000000002")
    let isPaidByTheNextUser = await billing.isTaxPackPaid(taxYear: 2026)
    XCTAssertFalse(isPaidByTheNextUser)
  }

  func testATaxPackChargeOfAnEndedSessionLeavesTheNextOneAlone() async {
    for answer in [PurchaseAnswer.fails(Self.networkError), .paid(active: false)] {
      let billing = makeBillingOnPaywall(userID: Self.buyer)
      revenueCat.purchaseAnswer = answer
      revenueCat.unfinished = []
      revenueCat.charged = unfinished(Self.pack, expiresIn: nil)
      revenueCat.holdsPurchase = true
      let asked = purchases
      let purchase = Task { await billing.purchaseTaxPack(Self.package(Self.pack)) }
      await wait { purchases == asked + 1 }

      billing.clearCache()
      store.setCurrentUserID("USER-2")
      revenueCat.holdsPurchase = false

      let bought = await purchase.value
      XCTAssertFalse(bought)
      XCTAssertNil(billing.errorMessage)
    }
  }

  // MARK: - RevenueCat's server is down, and the SDK answers itself

  func testAPurchaseCountsThroughTheStoreWhenTheSDKAnswersItself() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.isComputedOnDevice = true
    revenueCat.unfinished = [unfinished()]
    server.syncIsPro = false

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertTrue(bought)
    XCTAssertTrue(billing.isPro)
    XCTAssertNil(billing.errorMessage)
    XCTAssertTrue(isPending, "the server cannot know of it yet")
  }

  /// The same Apple ID has a subscription of another user.
  func testAPurchaseOfAnotherUserDoesNotCountWhenTheSDKAnswersItself() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.isActive = true
    revenueCat.isComputedOnDevice = true
    revenueCat.unfinished = [unfinished(token: "00000000-0000-0000-0000-000000000002")]
    server.syncIsPro = false

    await billing.restorePurchases()
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)

    // The same for a sign-in.
    billing.clearCache()
    let syncs = server.syncs
    billing.configureRevenueCat(userID: Self.buyer)
    await wait { server.syncs == syncs + 1 }
    await billing.refreshBillingContext()
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  func testNotActiveFromTheSDKItselfDoesNotEndAPendingPurchase() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()

    server.isDown = false
    server.syncIsPro = false
    revenueCat.isActive = false
    revenueCat.isComputedOnDevice = true
    await foreground(billing)
    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(isPending)

    revenueCat.isComputedOnDevice = false
    await foreground(billing)
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  // MARK: - What ends a pending purchase

  func testAPendingPurchaseStaysWhenRevenueCatDoesNotAnswer() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()

    server.isDown = false
    server.syncIsPro = false
    revenueCat.fetchFails = true
    await billing.reconcilePendingBackendSyncIfNeeded()
    await billing.refreshBillingContext()

    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(isPending)
  }

  /// The app comes to the foreground.
  private func foreground(_ billing: BillingManager) async {
    await billing.reconcilePendingBackendSyncIfNeeded()
    await billing.refreshBillingContext()
  }

  /// Paid with the server down. From then on RevenueCat cannot be reached.
  private func makeBillingWithProOnRevenueCatsWord() async -> BillingManager {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    server.syncIsPro = false
    _ = await billing.purchaseSelectedPackage()
    revenueCat.fetchFails = true
    return billing
  }

  func testWithoutRevenueCatTheServersFreeAnswerCountsOnceTheTimeIsOver() async throws {
    let billing = await makeBillingWithProOnRevenueCatsWord()
    server.isDown = false
    let end = try XCTUnwrap(revenueCat.endsAt)

    now = end.addingTimeInterval(-1)
    await foreground(billing)
    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(isPending)

    now = end.addingTimeInterval(1)
    await billing.refreshBillingContext()
    XCTAssertFalse(billing.isPro)
    XCTAssertEqual(billing.context?.plan, "free")
    XCTAssertTrue(isPending, "RevenueCat has not said that it is over")

    // It was renewed.
    revenueCat.fetchFails = false
    revenueCat.endsAt = end.addingTimeInterval(3600)
    await foreground(billing)
    XCTAssertTrue(billing.isPro)
  }

  func testWithoutRevenueCatAndTheServerProEndsWhenTheTimeIsOver() async throws {
    let end = try XCTUnwrap(revenueCat.endsAt)
    for isRestarted in [false, true] {
      now = Date()
      revenueCat.fetchFails = false
      var billing = await makeBillingWithProOnRevenueCatsWord()
      if isRestarted {
        billing = makeBilling()
        billing.configureRevenueCat(userID: "USER-1")
      }

      now = end.addingTimeInterval(-1)
      await foreground(billing)
      XCTAssertTrue(billing.isPro)

      now = end.addingTimeInterval(1)
      await foreground(billing)
      XCTAssertFalse(billing.isPro)
      XCTAssertTrue(isPending)
    }
  }

  func testAPurchaseWithoutAnEndStays() async {
    revenueCat.endsAt = nil
    let billing = await makeBillingWithProOnRevenueCatsWord()
    now = Date(timeIntervalSinceNow: 50 * 365 * 86_400)

    for isDown in [true, false] {
      server.isDown = isDown
      await foreground(billing)
      XCTAssertTrue(billing.isPro)
      XCTAssertTrue(isPending)
    }
  }

  /// RevenueCat keeps the entitlement active for a while after a payment that failed.
  func testRevenueCatsAnswerCountsMoreThanTheEnd() async throws {
    let billing = await makeBillingWithProOnRevenueCatsWord()
    revenueCat.fetchFails = false
    now = try XCTUnwrap(revenueCat.endsAt).addingTimeInterval(1)

    await foreground(billing)

    XCTAssertTrue(billing.isPro)
  }

  /// What RevenueCat's server sends after a payment that failed: only the subscription has both dates.
  private func answerInAGracePeriod(expiredAt: Date, until end: Date) throws -> CustomerInfo {
    let json = """
      {
        "request_date": "\(Date().ISO8601Format())",
        "subscriber": {
          "original_app_user_id": "USER-1", "first_seen": "2026-01-01T00:00:00Z", "non_subscriptions": {},
          "subscriptions": {
            "pro_yearly": {
              "purchase_date": "2026-01-01T00:00:00Z", "expires_date": "\(expiredAt.ISO8601Format())",
              "grace_period_expires_date": "\(end.ISO8601Format())", "store": "app_store", "period_type": "normal",
              "is_sandbox": true, "ownership_type": "PURCHASED"
            }
          },
          "entitlements": {
            "pro_access": {
              "product_identifier": "pro_yearly", "purchase_date": "2026-01-01T00:00:00Z",
              "expires_date": "\(end.ISO8601Format())"
            }
          }
        }
      }
      """
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(CustomerInfo.self, from: Data(json.utf8))
  }

  func testAGracePeriodCountsUntilItsEnd() async throws {
    let end = Date(timeIntervalSinceNow: 3600)
    let answer = try answerInAGracePeriod(expiredAt: Date(timeIntervalSinceNow: -60), until: end)
    let pro = try XCTUnwrap(answer.entitlements["pro_access"])
    XCTAssertTrue(pro.isActive)
    XCTAssertLessThan(try XCTUnwrap(pro.expirationDate), Date())
    revenueCat.answer = answer
    let billing = await makeBillingWithProOnRevenueCatsWord()

    now = end.addingTimeInterval(-60)
    for isDown in [true, false] {
      server.isDown = isDown
      await foreground(billing)
      XCTAssertTrue(billing.isPro)
    }

    now = end.addingTimeInterval(60)
    await foreground(billing)
    XCTAssertFalse(billing.isPro)
  }

  func testAnUnsentPaymentCountsUntilItEnds() async {
    let billing = await makeBillingAfterAChargeWithoutRevenueCat()
    server.isDown = true
    revenueCat.fetchFails = true

    // The store has renewed it.
    now = Date(timeIntervalSinceNow: 3700)
    revenueCat.unfinished = [unfinished(), unfinished(expiresIn: 7200)]
    await foreground(billing)
    XCTAssertTrue(billing.isPro)

    now = Date(timeIntervalSinceNow: 7300)
    await foreground(billing)
    XCTAssertFalse(billing.isPro)
  }

  func testAnUnsentPaymentCountsAfterSigningOutAndInAgain() async {
    let billing = await makeBillingAfterAChargeWithoutRevenueCat()
    revenueCat.fetchFails = true
    revenueCat.logInFails = true
    server.syncIsPro = false

    // Second time RevenueCat has somebody else, and the login fails.
    for otherUser in [nil, "USER-2"] {
      billing.clearCache()
      XCTAssertFalse(billing.isPro)
      if let otherUser { revenueCat.appUserID = otherUser }
      let syncs = server.syncs

      billing.configureRevenueCat(userID: Self.buyer)
      await wait { server.syncs == syncs + 1 }
      await foreground(billing)

      XCTAssertTrue(billing.isPro)
      XCTAssertTrue(isPending)
      XCTAssertNil(billing.errorMessage)
    }

    // Not for another user.
    billing.clearCache()
    store.setCurrentUserID("00000000-0000-0000-0000-000000000002")
    billing.configureRevenueCat(userID: "00000000-0000-0000-0000-000000000002")
    await wait { billing.errorMessage != nil }
    await billing.refreshBillingContext()
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
  }

  func testAFreeTrialDoesNotEndAPendingPurchase() async {
    let billing = makeBillingOnPaywall()
    server.isTrial = true

    let bought = await billing.purchaseSelectedPackage()
    XCTAssertTrue(bought)
    XCTAssertTrue(isPending)
    XCTAssertEqual(billing.context?.entitlementLevel, "pro_yearly")

    revenueCat.isActive = false
    await billing.reconcilePendingBackendSyncIfNeeded()
    XCTAssertFalse(isPending)
    XCTAssertEqual(billing.context?.entitlementLevel, "temporary")
  }

  func testASignInWithAnActivePurchaseCountsWhenTheServerIsDown() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.isActive = true
    server.isDown = true

    billing.configureRevenueCat(userID: "USER-2")
    await wait { server.syncs == 3 }

    XCTAssertTrue(billing.isPro)
    XCTAssertTrue(isPending)
    XCTAssertNil(billing.errorMessage)
  }

  /// A login with the same id would answer from the SDK's cache.
  func testTheSameUserSigningInAgainAsksRevenueCat() async {
    let billing = makeBillingOnPaywall()
    billing.clearCache()
    server.syncIsPro = false

    billing.configureRevenueCat(userID: "USER-1")
    await wait { server.syncs == 1 }

    XCTAssertEqual(revenueCat.calls, [])
    XCTAssertEqual(revenueCat.fetches, 1)
    XCTAssertFalse(billing.isPro)
  }

  // MARK: - An answer after the sign-out

  func testARefreshThatAnswersAfterTheSignOutIsDropped() async {
    let billing = makeBillingOnPaywall()
    server.isDown = true
    _ = await billing.purchaseSelectedPackage()
    server.isDown = false
    for isPro in [false, true] {
      server.contextIsPro = isPro
      server.holdsContext = true
      let asked = server.contexts
      let refresh = Task { await billing.refreshBillingContext() }
      await wait { server.contexts == asked + 1 }

      billing.clearCache()
      server.holdsContext = false
      await refresh.value

      XCTAssertNil(billing.context)
      XCTAssertFalse(billing.isPro)
      XCTAssertFalse(isPending)
    }
  }

  func testASyncOfAPurchaseEndsWithTheSignOut() async {
    let billing = makeBillingOnPaywall()
    server.heldSync = 1
    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { server.syncs == 1 }

    billing.clearCache()
    store.setCurrentUserID("USER-2")
    // Its retries would go out with the next user's token.
    server.isDown = true
    server.heldSync = nil
    _ = await purchase.value

    XCTAssertEqual(server.syncs, 1)
    XCTAssertNil(billing.context)
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
    XCTAssertNil(billing.errorMessage)
  }

  func testAPurchaseThatFailsAfterTheSignOutLeavesNoText() async {
    let billing = makeBillingOnPaywall(userID: Self.buyer)
    revenueCat.purchaseAnswer = .fails(Self.networkError)
    revenueCat.unfinished = [unfinished()]
    revenueCat.holdsPurchase = true
    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { revenueCat.calls.count == 1 }

    // The same user is back before the answer: only `clearCache` tells the two sessions apart.
    billing.clearCache()
    revenueCat.holdsPurchase = false

    let bought = await purchase.value
    XCTAssertFalse(bought)
    XCTAssertFalse(billing.isPro)
    XCTAssertFalse(isPending)
    XCTAssertNil(billing.errorMessage)
  }

  /// The first user's payment ends while the next user's purchase waits for the login.
  func testAPurchaseOfAnEndedSessionLeavesTheNextOneAlone() async {
    for answer in [PurchaseAnswer.cancelled, .fails(ErrorCode.purchaseCancelledError), .paid(active: true)] {
      let billing = makeBillingOnPaywall()
      revenueCat.appUserID = "USER-1"
      revenueCat.purchaseAnswer = answer
      revenueCat.holdsPurchase = true
      let asked = revenueCat.calls.count
      let first = Task { await billing.purchaseSelectedPackage() }
      await wait { revenueCat.calls.count == asked + 1 }

      switchUser(billing)
      revenueCat.holdsLogIn = true
      let second = Task { await billing.purchaseSelectedPackage() }
      await wait { billing.isPurchasing }
      billing.errorMessage = "The next user's text."
      revenueCat.holdsPurchase = false
      let firstBought = await first.value

      XCTAssertFalse(firstBought)
      XCTAssertTrue(billing.isPurchasing)
      XCTAssertEqual(billing.errorMessage, "The next user's text.")

      revenueCat.purchaseAnswer = .paid(active: true)
      revenueCat.holdsLogIn = false
      let secondBought = await second.value
      XCTAssertTrue(secondBought)
      XCTAssertEqual(revenueCat.paidFor, "USER-2")
      XCTAssertFalse(billing.isPurchasing)
    }
  }

  /// The same user is back, so only `clearCache` tells that nobody waits for the payment sheet.
  func testNothingStartsForASessionThatEndedDuringTheLogin() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.holdsLogIn = true
    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { revenueCat.calls == ["logIn USER-2"] }
    billing.clearCache()
    let restore = Task { await billing.restorePurchases() }
    await wait { billing.isRestoring }
    billing.clearCache()
    revenueCat.holdsLogIn = false

    let bought = await purchase.value
    await restore.value
    XCTAssertFalse(bought)
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2"])
    XCTAssertNil(billing.errorMessage)
    XCTAssertEqual(server.syncs, 0)
  }

  /// The first login ends when the same user has signed out and in again.
  func testASecondSignInOfTheSameUserIsFollowedUp() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.isActive = true
    revenueCat.holdsLogIn = true
    billing.configureRevenueCat(userID: "USER-2")
    await wait { revenueCat.calls == ["logIn USER-2"] }

    billing.clearCache()
    billing.configureRevenueCat(userID: "USER-2")
    revenueCat.holdsLogIn = false

    await wait { server.syncs == 1 && !isPending }
    XCTAssertTrue(billing.isPro)
  }

  // MARK: - It goes to the signed-in user

  private static let tryAgain = "Subscriptions are currently unavailable. Please try again later."

  /// USER-1 signs out and USER-2 signs in, with RevenueCat still on USER-1.
  private func switchUser(_ billing: BillingManager) {
    billing.clearCache()
    store.setCurrentUserID("USER-2")
    billing.packages = [Self.package("pro_yearly")]
    billing.context = Self.context(isPro: false)
  }

  func testAPurchaseLogsTheSignedInUserInFirst() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertTrue(bought)
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "purchase USER-2"])
    XCTAssertEqual(revenueCat.paidFor, "USER-2")
    XCTAssertEqual(server.syncs, 1)
  }

  func testNothingIsBoughtOrRestoredWhenTheLoginFails() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.logInFails = true

    let bought = await billing.purchaseSelectedPackage()
    XCTAssertFalse(bought)
    XCTAssertFalse(billing.isPro)
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)

    let boughtPack = await billing.purchaseTaxPack(Self.package("norviq_tax_pack_2026"))
    XCTAssertFalse(boughtPack)
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)

    await billing.restorePurchases()
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)

    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "logIn USER-2", "logIn USER-2"])
    XCTAssertEqual(server.syncs, 0)
    XCTAssertFalse(isPending)
  }

  func testNothingIsBoughtAfterTheLoginTookTooLong() async {
    let billing = makeBillingOnPaywall(loginTimeLimit: .milliseconds(200))
    switchUser(billing)
    revenueCat.holdsLogIn = true

    let bought = await billing.purchaseSelectedPackage()
    XCTAssertFalse(bought)
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)
    await billing.restorePurchases()
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)

    // The login answers during the next user's purchase, which waits for it.
    billing.clearCache()
    store.setCurrentUserID("USER-3")
    billing.packages = [Self.package("pro_yearly")]
    let next = Task { await billing.purchaseSelectedPackage() }
    await wait { billing.isPurchasing }
    revenueCat.holdsLogIn = false

    let nextBought = await next.value
    XCTAssertTrue(nextBought)
    XCTAssertEqual(revenueCat.paidFor, "USER-3")
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "logIn USER-3", "purchase USER-3"])
  }

  /// The user is still the same, and may have left the paywall.
  func testALateLoginStartsNoPayment() async {
    let billing = makeBillingOnPaywall(loginTimeLimit: .milliseconds(100))
    switchUser(billing)
    revenueCat.holdsLogIn = true
    let bought = await billing.purchaseSelectedPackage()
    XCTAssertFalse(bought)

    revenueCat.holdsLogIn = false
    await wait { revenueCat.appUserID == "USER-2" }
    try? await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2"])
    XCTAssertFalse(billing.isPro)

    let boughtNow = await billing.purchaseSelectedPackage()
    XCTAssertTrue(boughtNow)
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "purchase USER-2"])
  }

  func testAPaymentHasNoTimeLimit() async {
    let billing = makeBillingOnPaywall(loginTimeLimit: .milliseconds(50))
    revenueCat.holdsPurchase = true
    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { revenueCat.calls.count == 1 }
    try? await Task.sleep(for: .milliseconds(200))
    XCTAssertTrue(billing.isPurchasing)
    revenueCat.holdsPurchase = false

    let bought = await purchase.value
    XCTAssertTrue(bought)
  }

  func testACancelLeavesNoTextOfALoginThatFailed() async {
    let billing = makeBillingOnPaywall()
    let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseCancelledError.rawValue)
    for answer in [PurchaseAnswer.cancelled, .fails(error)] {
      for isPack in [false, true] {
        revenueCat.purchaseAnswer = answer
        revenueCat.holdsPurchase = true
        let asked = revenueCat.calls.count
        let purchase = Task {
          isPack
            ? await billing.purchaseTaxPack(Self.package("norviq_tax_pack_2026"))
            : await billing.purchaseSelectedPackage()
        }
        await wait { revenueCat.calls.count == asked + 1 }
        billing.errorMessage = "The login failed."
        revenueCat.holdsPurchase = false

        let bought = await purchase.value
        XCTAssertFalse(bought)
        XCTAssertNil(billing.errorMessage)
      }
    }
  }

  /// The last retry of the login's sync fails when the purchase is already through.
  func testAFailedSyncOfALoginLeavesNoTextBesideAPurchase() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    server.isDown = true
    server.heldSync = 3
    billing.configureRevenueCat(userID: "USER-2")
    await wait { server.syncs == 3 }

    server.isDown = false
    let bought = await billing.purchaseSelectedPackage()
    XCTAssertTrue(bought)
    XCTAssertEqual(server.syncs, 4)
    server.isDown = true
    server.heldSync = nil
    try? await Task.sleep(for: .milliseconds(100))

    XCTAssertTrue(billing.isPro)
    XCTAssertNil(billing.errorMessage)
  }

  func testATaxPackAndARestoreLogTheSignedInUserInFirst() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    let boughtPack = await billing.purchaseTaxPack(Self.package("norviq_tax_pack_2026"))
    XCTAssertTrue(boughtPack)
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "purchase USER-2"])

    billing.clearCache()
    store.setCurrentUserID("USER-3")
    await billing.restorePurchases()
    XCTAssertEqual(revenueCat.calls.suffix(2), ["logIn USER-3", "restore USER-3"])
  }

  /// RevenueCat and the backend both tell ids apart by case.
  func testAnIDInAnotherCaseIsAnotherUser() async {
    let billing = makeBillingOnPaywall()
    revenueCat.appUserID = "user-1"

    _ = await billing.purchaseSelectedPackage()

    XCTAssertEqual(revenueCat.calls, ["logIn USER-1", "purchase USER-1"])
  }

  func testNothingIsBoughtForAPreviousUserWhenNobodyIsSignedIn() async {
    let billing = makeBillingOnPaywall()
    store.setCurrentUserID("")

    let bought = await billing.purchaseSelectedPackage()

    XCTAssertFalse(bought)
    XCTAssertEqual(billing.errorMessage, Self.tryAgain)
    XCTAssertEqual(revenueCat.calls, [])
  }

  func testAFailedLoginIsTriedAgain() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.logInFails = true
    billing.configureRevenueCat(userID: "USER-2")
    await wait { billing.errorMessage != nil }
    XCTAssertEqual(revenueCat.appUserID, "USER-1")

    revenueCat.logInFails = false
    billing.configureRevenueCat(userID: "USER-2")
    await wait { server.syncs == 1 }
    XCTAssertEqual(revenueCat.appUserID, "USER-2")

    // Now it is done, and not repeated.
    billing.configureRevenueCat(userID: "USER-2")
    try? await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "logIn USER-2"])
  }

  func testAPurchaseWaitsForALoginThatIsRunning() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.holdsLogIn = true
    billing.configureRevenueCat(userID: "USER-2")
    await wait { revenueCat.calls == ["logIn USER-2"] }

    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { billing.isPurchasing }
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2"])
    revenueCat.holdsLogIn = false

    let bought = await purchase.value
    XCTAssertTrue(bought)
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "purchase USER-2"])
  }

  func testTwoLoginsEndWithTheUserWhoIsSignedInNow() async {
    let billing = makeBillingOnPaywall()
    switchUser(billing)
    revenueCat.holdsLogIn = true
    billing.configureRevenueCat(userID: "USER-2")
    await wait { revenueCat.calls == ["logIn USER-2"] }

    billing.clearCache()
    store.setCurrentUserID("USER-3")
    billing.configureRevenueCat(userID: "USER-3")
    // Asked for by someone who had already gone.
    billing.configureRevenueCat(userID: "USER-2")
    try? await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2"], "one at a time")

    revenueCat.holdsLogIn = false
    await wait { server.syncs == 1 }
    try? await Task.sleep(for: .milliseconds(50))

    XCTAssertEqual(revenueCat.appUserID, "USER-3")
    XCTAssertEqual(revenueCat.calls, ["logIn USER-2", "logIn USER-3"])
    XCTAssertEqual(server.syncs, 1, "only the login of the current user counts")
  }

  func testALoginWaitsForThePayment() async {
    let billing = makeBillingOnPaywall()
    revenueCat.holdsPurchase = true
    let purchase = Task { await billing.purchaseSelectedPackage() }
    await wait { revenueCat.calls == ["purchase USER-1"] }

    switchUser(billing)
    billing.configureRevenueCat(userID: "USER-2")
    try? await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(revenueCat.calls, ["purchase USER-1"])
    revenueCat.holdsPurchase = false

    let bought = await purchase.value
    XCTAssertEqual(revenueCat.paidFor, "USER-1")
    XCTAssertFalse(bought, "USER-2 bought nothing")
    XCTAssertFalse(isPending)
    await wait { revenueCat.appUserID == "USER-2" && server.syncs == 1 && !isPending }
  }
}
