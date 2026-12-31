import Factory
import Foundation
import Observation
import PostHog
import RevenueCat
import StoreKit
import StockPlanShared
import UIKit

@MainActor
@Observable
final class BillingManager {
  nonisolated deinit {}

  typealias BillingClientFactory = @MainActor @Sendable (URL, String?) -> BillingHTTPClient
  typealias RevenueCatAPIKeyProvider = @MainActor @Sendable () -> String?
  typealias SubscriptionURLOpener = @MainActor @Sendable (URL) -> Void
  typealias AppleSubscriptionManagementOpener = @MainActor @Sendable () async throws -> Bool

  private enum Keys {
    static let entitlementLevel = "billing.entitlement_level"
    static let isPro = "billing.is_pro"
    static let generatedAt = "billing.generated_at"
    /// Set when a RevenueCat purchase succeeded but the backend entitlement sync did not. Drives
    /// a later reconcile so the user is not left charged-but-not-pro after a transient failure.
    static let pendingBackendSync = "billing.pending_backend_sync"
    /// Set while the cached Pro is RevenueCat's or the store's word, and not the backend's: when what
    /// was paid for ends, or `Date.distantFuture` if it has no end.
    static let unconfirmedProEndsAt = "billing.unconfirmed_pro_ends_at"
  }

  private enum Constants {
    static let entitlementID = "pro_access"
    static let annualProductID = "pro_yearly"
    static let legacyAnnualProductID = "pro_annual"
    static let monthlyProductID = "pro_monthly"
    static let weeklyProductID = "pro_weekly"
    static let noActivePurchases = "No active purchases found for this account."
  }

  /// Pro on RevenueCat's or the store's word.
  private struct PaidPro {
    let productID: String
    /// `Date.distantFuture` if it has no end.
    let endsAt: Date
  }

  /// What RevenueCat says about the user's Pro, or the store if RevenueCat cannot say.
  private enum ProStatus {
    case active(PaidPro)
    case notActive
    case unknown
  }

  nonisolated private struct RevenueCatUserError: LocalizedError {
    let errorDescription: String? = "Subscriptions are currently unavailable. Please try again later."
  }

  static var revenueCatEntitlementID: String { Constants.entitlementID }
  static var annualProductID: String { Constants.annualProductID }

  var context: BillingContextResponse?
  var packages: [Package] = []
  var selectedProductID = Constants.annualProductID
  var selectedPackage: Package? {
    packages.first { $0.storeProduct.productIdentifier == selectedProductID }
  }
  var isLoading = false
  var isPurchasing = false
  var isRestoring = false
  var errorMessage: String?
  var restoreStatusMessage: String?
  var restoreStatusIsSuccess = false

  private let environmentManager: AppEnvironmentManager
  private let authSessionManager: AuthSessionManaging
  private let sessionStore: AuthSessionStoring
  private let billingClientFactory: BillingClientFactory
  private let revenueCatAPIKeyProvider: RevenueCatAPIKeyProvider
  private let subscriptionURLOpener: SubscriptionURLOpener
  private let appleSubscriptionManagementOpener: AppleSubscriptionManagementOpener
  private let revenueCat: RevenueCatClient
  /// Goes up when RevenueCat confirms a purchase. What the server was asked before is then out of date.
  private var confirmedPurchases = 0
  /// How long a payment or a restore waits for RevenueCat's login.
  private let loginTimeLimit: Duration
  /// In seconds, before the first retry of a sync. It doubles each time.
  private let syncRetryDelay: Double
  private let now: @MainActor () -> Date
  /// The last of the logins, purchases and restores (see `inRevenueCatTurn`).
  private var lastRevenueCatTurn: Task<Void, Never>?
  /// The user whose RevenueCat login has succeeded and was followed up. Nil after a failed one, so
  /// that it is tried again.
  private var configuredUserID: String?
  private var didConfigureRevenueCat = false
  private var hasUserSelectedProduct = false
  /// Goes up at every `clearCache`. What was asked for before belongs to a user
  /// who has signed out, and is not applied any more.
  private var clears = 0
  /// Tax packs that the signed-in user has paid for and the server has not opened yet, as far as
  /// this run of the app knows. The server has them later than the store and RevenueCat.
  private var paidTaxPacks: Set<String> = []
  private let uiTestBillingTier: String?

  init(
    environmentManager: AppEnvironmentManager,
    authSessionManager: AuthSessionManaging,
    sessionStore: AuthSessionStoring,
    billingClientFactory: @escaping BillingClientFactory = { baseURL, token in
      BillingHTTPClient(
        baseURL: baseURL,
        authTokenProvider: { token }
      )
    },
    revenueCatAPIKeyProvider: @escaping RevenueCatAPIKeyProvider = {
      Bundle.main.object(forInfoDictionaryKey: "RevenueCatAPIKey") as? String
    },
    subscriptionURLOpener: @escaping SubscriptionURLOpener = { url in
      UIApplication.shared.open(url)
    },
    appleSubscriptionManagementOpener: @escaping AppleSubscriptionManagementOpener = BillingManager.defaultAppleSubscriptionManagementOpener,
    revenueCat: RevenueCatClient = LiveRevenueCatClient(),
    loginTimeLimit: Duration = .seconds(15),
    syncRetryDelay: Double = 0.5,
    now: @escaping @MainActor () -> Date = { Date() }
  ) {
    self.environmentManager = environmentManager
    self.authSessionManager = authSessionManager
    self.sessionStore = sessionStore
    self.billingClientFactory = billingClientFactory
    self.revenueCatAPIKeyProvider = revenueCatAPIKeyProvider
    self.subscriptionURLOpener = subscriptionURLOpener
    self.appleSubscriptionManagementOpener = appleSubscriptionManagementOpener
    self.revenueCat = revenueCat
    self.loginTimeLimit = loginTimeLimit
    self.syncRetryDelay = syncRetryDelay
    self.now = now
    self.uiTestBillingTier = Self.normalizedUITestBillingTier()
    loadCachedEntitlement()
    applyUITestBillingContextIfNeeded()
  }

  var isPro: Bool {
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-ui_test_pro_user") {
      return true
    }
    #endif
    return context.map(Self.isPremiumContext)
      ?? UserDefaults.standard.bool(forKey: Keys.isPro)
  }

  var trialDaysRemaining: Int? {
    context?.trialDaysRemaining
  }

  /// True when the user's free trial has ended and they are not currently entitled.
  /// Drives the trial-ended banner on Home. Stays false for never-trialed free users
  /// and active subscribers, so the banner only shows to expired-trial users.
  var shouldShowTrialEndedBanner: Bool {
    guard !isPro else { return false }
    return context?.trialExpired ?? false
  }

  var currentPlanID: String {
    context?.subscription?.plan ?? context?.plan ?? selectedProductID
  }

  var currentPlanDisplayName: String {
    Self.planDisplayName(for: currentPlanID)
  }

  var subscriptionRenewsOrExpiresAt: Date? {
    context?.subscription?.renewsOrExpiresAt
  }

  var subscriptionAccessEndsAt: Date? {
    context?.subscription?.accessEndsAt ?? context?.subscription?.periodEndsAt
  }

  var isCancelledButActive: Bool {
    context?.subscription?.isCancelledButActive ?? false
  }

  var hasBillingIssue: Bool {
    context?.subscription?.hasBillingIssue ?? false
  }

  var pendingPlanDisplayName: String? {
    guard let pendingPlan = context?.subscription?.pendingPlan, !pendingPlan.isEmpty else {
      return nil
    }
    return Self.planDisplayName(for: pendingPlan)
  }

  var pendingPlanEffectiveAt: Date? {
    context?.subscription?.pendingPlanEffectiveAt
  }

  var availableUpgradePlanOptions: [BillingPlanOptionDTO] {
    let options = context?.planOptions.isEmpty == false
      ? context?.planOptions ?? []
      : Self.fallbackPlanOptions(currentPlan: currentPlanID, isPremium: isPro)
    return options
      .map(Self.normalizedPlanOption)
      .filter { $0.changeKind == "upgrade" }
  }

  /// Returns whether a named feature is available for the current user.
  ///
  /// Checks the `features` list from the server-provided `BillingContextResponse` first,
  /// which allows individual features to be toggled server-side without an app update.
  /// Falls back to `isPro` when no server-side descriptor is found for the given key.
  ///
  /// - Parameter key: The raw feature key (e.g. `"household_partner"`, `"year_overview"`).
  /// - Returns: `true` if the feature is available, `false` otherwise.
  func isFeatureAvailable(_ key: String) -> Bool {
    context?.features.first(where: { $0.key == key })?.available ?? isPro
  }

  var annualPackage: Package? {
    packages.first { $0.storeProduct.productIdentifier == Constants.annualProductID }
  }

  var monthlyPackage: Package? {
    packages.first { $0.storeProduct.productIdentifier == Constants.monthlyProductID }
  }

  var weeklyPackage: Package? {
    packages.first { $0.storeProduct.productIdentifier == Constants.weeklyProductID }
  }

  /// True when the selected StoreKit product includes a free-trial introductory offer.
  var selectedPlanHasFreeTrial: Bool {
    guard let intro = selectedPackage?.storeProduct.introductoryDiscount else { return false }
    return intro.paymentMode == .freeTrial
  }

  /// Returns the number of free trial days for the given package (if it advertises a free trial introductory offer).
  /// This value comes from the App Store product metadata via RevenueCat and will be nil when no
  /// introductory offer is configured in App Store Connect.
  func freeTrialDays(for package: Package?) -> Int? {
    guard let intro = package?.storeProduct.introductoryDiscount,
          intro.paymentMode == .freeTrial else {
      return nil
    }
    return Self.trialDays(from: intro.subscriptionPeriod)
  }

  /// Dynamic subtitle for the Annual plan card. Shows the real free trial length when an
  /// introductory offer exists on the product (from ASC), otherwise a safe value label.
  /// This prevents the UI from advertising a trial that the sandbox (or production) payment
  /// sheet will not actually present.
  var annualPlanSubtitle: String {
    if let days = freeTrialDays(for: annualPackage) {
      return days == 1 ? "1-day free trial" : "\(days)-day free trial"
    }
    return "Best value"
  }

  /// Primary paywall button title — trial wording only when StoreKit confirms a free trial.
  var purchaseCTATitle: String {
    guard selectedPackage != nil else {
      return "Subscriptions Unavailable"
    }
    guard selectedPlanHasFreeTrial, let trialDays = selectedPlanFreeTrialDays else {
      return "Subscribe"
    }
    return trialDays == 1 ? "Start Free Trial" : "Start \(trialDays)-Day Free Trial"
  }

  var canPurchaseSelectedPackage: Bool {
    selectedPackage != nil
  }

  /// Auto-renew disclosure required near the subscribe button (Guideline 3.1.2).
  var subscriptionDisclosureText: String {
    guard let product = selectedPackage?.storeProduct else {
      return "Subscriptions are currently unavailable. Please try again later."
    }

    let price = product.localizedPriceString
    let periodLabel = Self.subscriptionPeriodLabel(for: product)

    if selectedPlanHasFreeTrial, let trialDays = selectedPlanFreeTrialDays {
      return
        "After your \(trialDays)-day free trial, you will be charged \(price)\(periodLabel) unless you cancel. \(Self.defaultSubscriptionDisclosure)"
    }

    return "\(price)\(periodLabel) will be charged to your Apple ID account at confirmation of purchase. \(Self.defaultSubscriptionDisclosure)"
  }

  func configureAnonymousIfNeeded() {
    guard uiTestBillingTier == nil else { return }
    guard !didConfigureRevenueCat else { return }
    guard let apiKey = revenueCatAPIKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !apiKey.isEmpty,
          !apiKey.contains("$(") else {
      errorMessage = "RevenueCat API key is not configured."
      return
    }
    revenueCat.configure(apiKey: apiKey, appUserID: nil)
    didConfigureRevenueCat = true
  }

  func configureForCurrentUser() {
    guard uiTestBillingTier == nil else { return }
    Task {
      let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !userID.isEmpty else { return }
      configureRevenueCat(userID: userID)
    }
  }

  func configureRevenueCat(userID: String) {
    guard uiTestBillingTier == nil else { return }
    guard configuredUserID != userID else { return }

    guard let apiKey = revenueCatAPIKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !apiKey.isEmpty,
          !apiKey.contains("$(") else {
      errorMessage = "RevenueCat API key is not configured."
      return
    }

    if didConfigureRevenueCat {
      let started = clears
      Task {
        await performRevenueCatLogin(userID: userID, started: started)
      }
    } else {
      revenueCat.configure(apiKey: apiKey, appUserID: userID)
      didConfigureRevenueCat = true
      configuredUserID = userID
    }
  }

  /// Links RevenueCat identity after sign-in and syncs entitlements with the backend.
  /// Call after authentication and when reconciling anonymous pre-login purchases.
  func linkCurrentUserAndSyncEntitlements() async {
    guard uiTestBillingTier == nil else { return }

    let started = clears
    let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !userID.isEmpty else { return }

    if configuredUserID != userID {
      configureRevenueCat(userID: userID)
    } else if didConfigureRevenueCat, revenueCat.isAnonymous {
      await performRevenueCatLogin(userID: userID, started: started)
    }

    await reconcilePendingBackendSyncIfNeeded()
  }

  func refreshBillingContext() async {
    guard uiTestBillingTier == nil else {
      applyUITestBillingContextIfNeeded()
      return
    }
    let started = clears
    let confirmed = confirmedPurchases
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }
    do {
      let context = try await authorized { try await $0.fetchContext() }
      guard started == clears, confirmed == confirmedPurchases else { return }
      guard hasPendingBackendSync, !Self.isPaidContext(context) else {
        apply(context)
        return
      }
      let status = await askRevenueCat()
      guard started == clears, confirmed == confirmedPurchases else { return }
      apply(context, status: status)
    } catch {
      guard started == clears, confirmed == confirmedPurchases else { return }
      errorMessage = error.localizedDescription
    }
  }

  func loadOfferings() async {
    let started = clears
    let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    if userID.isEmpty {
      configureAnonymousIfNeeded()
    } else {
      configureRevenueCat(userID: userID)
    }
    
    guard didConfigureRevenueCat else { return }

    do {
      let offerings = try await revenueCat.offerings()
      guard started == clears else { return }
      let availablePackages = offerings.current?.availablePackages ?? []
      packages = availablePackages
      if !hasUserSelectedProduct {
        selectedProductID = availablePackages.first { $0.storeProduct.productIdentifier == Constants.annualProductID }
          .map { $0.storeProduct.productIdentifier }
          ?? availablePackages.first?.storeProduct.productIdentifier
          ?? Constants.annualProductID
      }
    } catch {
      guard started == clears else { return }
      errorMessage = error.localizedDescription
    }
  }

  func select(productID: String) {
    selectedProductID = productID
    hasUserSelectedProduct = true
  }

  func purchaseSelectedPackage() async -> Bool {
    guard let selectedPackage else {
      errorMessage = "\(selectedPlanDisplayName) plan is currently unavailable. Please try again later."
      return false
    }

    let started = clears
    let userID = await signedInUserID()
    guard started == clears else { return false }
    startRevenueCat(userID: userID)

    guard didConfigureRevenueCat else { return false }

    isPurchasing = true
    errorMessage = nil
    clearRestoreStatus()
    // Later, it may be the next user's purchase that is under way.
    defer { if started == clears { isPurchasing = false } }

    do {
      let result = try await purchase(selectedPackage, for: userID, started: started)
      guard !result.userCancelled else {
        if started == clears { errorMessage = nil }
        return false
      }
      PostHogSDK.shared.capture("subscription_purchased", properties: [
        "product_id": selectedPackage.storeProduct.productIdentifier,
      ])
      let status = await proStatus(of: result.customerInfo, userID: userID)
      // The buyer signed out meanwhile, and nothing is applied to whoever is
      // here now. The backend learns of the purchase from RevenueCat's webhook,
      // or if the buyer signs in again before the app is closed.
      guard await signedInUserID() == userID, started == clears else { return false }

      guard case let .active(pro) = status else {
        // The store took the purchase, and RevenueCat does not grant Pro for it. The next
        // foreground asks the backend.
        markPendingBackendSync()
        errorMessage = Constants.noActivePurchases
        return false
      }

      // The charge has gone through, so from here on nothing is a purchase error.
      await applyAndSyncPurchase(pro, started: started)
      guard started == clears else { return false }
      errorMessage = nil
      return true
    } catch where (error as? ErrorCode) == .purchaseCancelledError {
      // How the SDK reports a cancel when it has no customer to return with it.
      if started == clears { errorMessage = nil }
      return false
    } catch {
      let productID = selectedPackage.storeProduct.productIdentifier
      let charged = await charged(productID: productID, userID: userID, despite: error)
      guard await signedInUserID() == userID, started == clears else { return false }
      if let charged {
        // RevenueCat could not be reached after the payment. The SDK sends it again, and the next
        // foreground asks RevenueCat and the backend.
        PostHogSDK.shared.capture("subscription_purchased", properties: ["product_id": productID])
        recordPurchase(charged)
        errorMessage = nil
        return true
      }
      errorMessage = error.localizedDescription
      return false
    }
  }

  // MARK: - Per-year filing pack (consumable)

  /// RevenueCat product id for one tax year's filing pack. Must match the
  /// backend's TaxPackEntitlementService, which grants access from the webhook.
  static func taxPackProductID(taxYear: Int) -> String {
    "norviq_tax_pack_\(taxYear)"
  }

  /// The pack package for a year, from any offering, or nil when the store
  /// does not sell one (year not yet configured in RevenueCat, or offline).
  func taxPackPackage(taxYear: Int) async -> Package? {
    let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    if userID.isEmpty {
      configureAnonymousIfNeeded()
    } else {
      configureRevenueCat(userID: userID)
    }
    guard didConfigureRevenueCat else { return nil }
    let productID = Self.taxPackProductID(taxYear: taxYear)
    do {
      let offerings = try await revenueCat.offerings()
      return offerings.all.values
        .flatMap(\.availablePackages)
        .first { $0.storeProduct.productIdentifier == productID }
    } catch {
      return nil
    }
  }

  /// Buys one year's pack. Unlike a subscription this never flips `isPro`:
  /// the backend grants the pack from RevenueCat's webhook, so callers reload
  /// the filing preview afterwards instead of reading a local flag. True as soon as the store has
  /// taken the payment, also when RevenueCat could not be reached after it, and without another
  /// payment for a pack that is paid for already.
  func purchaseTaxPack(_ package: Package) async -> Bool {
    // One purchase at a time. A sign-out resets this too (`clearCache`).
    guard !isPurchasing else { return false }
    let productID = package.storeProduct.productIdentifier
    let started = clears
    isPurchasing = true
    errorMessage = nil
    defer { if started == clears { isPurchasing = false } }
    let userID = await signedInUserID()
    guard started == clears else { return false }
    startRevenueCat(userID: userID)
    guard didConfigureRevenueCat else { return false }
    if await isTaxPackPaid(productID, userID: userID) { return true }
    do {
      let result = try await purchase(package, for: userID, started: started)
      guard !result.userCancelled else {
        if started == clears { errorMessage = nil }
        return false
      }
    } catch where (error as? ErrorCode) == .purchaseCancelledError {
      if started == clears { errorMessage = nil }
      return false
    } catch {
      let isCharged = Self.canFollowAPayment(error)
        ? await isTaxPackPaid(productID, userID: userID) : false
      guard await signedInUserID() == userID, started == clears else { return false }
      guard isCharged else {
        errorMessage = error.localizedDescription
        return false
      }
    }
    PostHogSDK.shared.capture("tax_pack_purchased", properties: ["product_id": productID])
    // The buyer signed out meanwhile, and whoever is here now has no pack to wait for.
    guard await signedInUserID() == userID, started == clears else { return false }
    paidTaxPacks.insert(productID)
    errorMessage = nil
    return true
  }

  /// The signed-in user has paid for this year's pack, and the server has not opened it yet. A
  /// payment that RevenueCat does not have is sent again.
  func isTaxPackPaid(taxYear: Int) async -> Bool {
    await isTaxPackPaid(Self.taxPackProductID(taxYear: taxYear), userID: await signedInUserID())
  }

  /// The server has opened this year's pack. If it closes it again, after a refund, the pack is for
  /// sale again.
  func forgetTaxPack(taxYear: Int) {
    paidTaxPacks.remove(Self.taxPackProductID(taxYear: taxYear))
  }

  private func isTaxPackPaid(_ productID: String, userID: String) async -> Bool {
    let started = clears
    let isUnfinished = await hasUnfinishedTaxPack(productID, userID: userID)
    guard await signedInUserID() == userID, started == clears else { return false }
    if isUnfinished { paidTaxPacks.insert(productID) }
    return paidTaxPacks.contains(productID)
  }

  /// A pack has no end date. The store lists it until the SDK has finished it, so one that was
  /// delivered does not count.
  private func hasUnfinishedTaxPack(_ productID: String, userID: String) async -> Bool {
    guard let token = UUID(uuidString: userID),
          await revenueCat.unfinishedPurchases().contains(where: {
            $0.appAccountToken == token && $0.productID == productID
          }) else { return false }
    // Before it answers, the SDK sends RevenueCat what it does not have yet.
    Task {
      guard didConfigureRevenueCat, isRevenueCatUser(userID) else { return }
      _ = try? await revenueCat.fetchCustomerInfo()
    }
    return true
  }

  func restorePurchases() async {
    guard uiTestBillingTier == nil else {
      applyUITestBillingContextIfNeeded()
      recordRestoreResult(foundActiveRevenueCatEntitlement: isPro, syncedContext: context)
      return
    }
    let started = clears
    let userID = await signedInUserID()
    guard started == clears else { return }
    startRevenueCat(userID: userID)
    guard didConfigureRevenueCat else {
      if errorMessage == nil {
        errorMessage = "Subscriptions are currently unavailable. Please try again later."
      }
      return
    }

    isRestoring = true
    errorMessage = nil
    clearRestoreStatus()
    defer { if started == clears { isRestoring = false } }

    do {
      let customerInfo = try await withRevenueCatUser(userID, started: started) {
        try await self.revenueCat.restorePurchases()
      }
      let status = await proStatus(of: customerInfo, userID: userID)
      guard await signedInUserID() == userID, started == clears else { return }
      try await follow(status, started: started)
      guard started == clears else { return }
      errorMessage = nil
      // PostHog: Track successful subscription restore
      PostHogSDK.shared.capture("subscription_restored")

    } catch {
      guard started == clears else { return }
      errorMessage = error.localizedDescription
      clearRestoreStatus()
    }
  }

  /// Before a payment or a restore, which log in themselves if they have to.
  private func startRevenueCat(userID: String) {
    if userID.isEmpty {
      configureAnonymousIfNeeded()
    } else if !didConfigureRevenueCat {
      configureRevenueCat(userID: userID)
    }
  }

  func manageSubscription() async {
    guard uiTestBillingTier == nil else {
      await openAppleSubscriptionManagementOrSetError()
      return
    }

    let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !userID.isEmpty else {
      await openAppleSubscriptionManagementOrSetError()
      return
    }

    errorMessage = nil
    clearRestoreStatus()
    do {
      let response = try await authorized { try await $0.createManagementURL() }
      subscriptionURLOpener(response.managementURL)
    } catch {
      await openAppleSubscriptionManagementOrSetError()
    }
  }

  func clearCache() {
    clears += 1
    context = nil
    packages = []
    selectedProductID = Constants.annualProductID
    hasUserSelectedProduct = false
    configuredUserID = nil
    errorMessage = nil
    isPurchasing = false
    isRestoring = false
    paidTaxPacks = []
    clearRestoreStatus()
    UserDefaults.standard.removeObject(forKey: Keys.entitlementLevel)
    UserDefaults.standard.removeObject(forKey: Keys.isPro)
    UserDefaults.standard.removeObject(forKey: Keys.generatedAt)
    UserDefaults.standard.removeObject(forKey: Keys.pendingBackendSync)
    UserDefaults.standard.removeObject(forKey: Keys.unconfirmedProEndsAt)
  }

  /// `started` is `clears` from when the user asked, or signed in. `confirmed` is
  /// `confirmedPurchases` from when `status` was asked for: a later purchase has its own sync.
  private func restoreBackendEntitlement(started: Int, confirmed: Int, status: ProStatus) async throws {
    guard started == clears else { throw AuthSessionError.notAuthenticated }
    guard confirmed == confirmedPurchases else { return }
    let context = try await authorized { try await $0.restorePurchases() }
    guard started == clears else { throw AuthSessionError.notAuthenticated }
    guard confirmed == confirmedPurchases else { return }
    apply(context, status: status)
    if Self.isPaidContext(context) {
      clearPendingBackendSync()
    }
  }

  private func performRevenueCatLogin(userID: String, started: Int) async {
    let confirmed = confirmedPurchases
    do {
      let login = try await inRevenueCatTurn { () -> ProStatus? in
        // Done by an earlier turn, or for someone who is not signed in any more.
        guard self.configuredUserID != userID, await self.signedInUserID() == userID, started == self.clears else {
          return nil
        }
        let status: ProStatus
        if self.isRevenueCatUser(userID) {
          // Logged in for a payment, or before a sign-out. Another login would answer from the cache.
          status = await self.askRevenueCat()
        } else {
          do {
            let customerInfo = try await self.logInToRevenueCat(userID)
            status = await self.proStatus(of: customerInfo, userID: userID)
          } catch {
            guard let paid = await self.unfinishedPro(userID: userID) else { throw error }
            status = .active(paid)
          }
        }
        guard await self.signedInUserID() == userID, started == self.clears else { return nil }
        // Without RevenueCat the login is not done, and is tried again.
        guard self.isRevenueCatUser(userID) else { return status }
        if case .unknown = status { return status }
        self.configuredUserID = userID
        return status
      }
      // A purchase or a restore that was confirmed meanwhile has its own sync.
      guard let status = login, started == clears, confirmed == confirmedPurchases else { return }
      try await follow(status, started: started)
    } catch {
      guard started == clears, confirmed == confirmedPurchases else { return }
      errorMessage = error.localizedDescription
    }
  }

  /// After a login or a restore: shows what RevenueCat says, and brings it to the backend.
  private func follow(_ status: ProStatus, started: Int) async throws {
    if case let .active(pro) = status {
      await applyAndSyncPurchase(pro, started: started)
    } else {
      try await syncBackendEntitlement(started: started, status: status)
    }
  }

  /// RevenueCat records a purchase for the user it has when the payment ends, and keeps the user of
  /// the login that answers last. So logins, purchases and restores run one after the other.
  private func inRevenueCatTurn<T: Sendable>(
    _ work: @escaping @MainActor () async throws -> T
  ) async throws -> T {
    let previous = lastRevenueCatTurn
    let turn = Task {
      await previous?.value
      return try await work()
    }
    lastRevenueCatTurn = Task { _ = await turn.result }
    return try await turn.value
  }

  private func purchase(
    _ package: Package, for userID: String, started: Int
  ) async throws -> (customerInfo: CustomerInfo, userCancelled: Bool) {
    try await withRevenueCatUser(userID, started: started) {
      try await self.revenueCat.purchase(package)
    }
  }

  /// Runs a payment or a restore with `userID` as RevenueCat's user. Throws, before anything is
  /// bought, if the login fails, if it takes longer than `loginTimeLimit`, or if the session has
  /// ended by then. After the limit only the caller stops waiting: the SDK's login cannot be
  /// cancelled and changes the user whenever it answers, so the next turn still waits for it.
  private func withRevenueCatUser<T: Sendable>(
    _ userID: String, started: Int, _ work: @escaping @MainActor () async throws -> T
  ) async throws -> T {
    let gate = LoginGate()
    let turn = Task {
      try await self.inRevenueCatTurn {
        guard !gate.isSettled, gate.settle(await self.becomeRevenueCatUser(userID, started: started)) else {
          throw RevenueCatUserError()
        }
        return try await work()
      }
    }
    let limit = Task {
      try await Task.sleep(for: self.loginTimeLimit)
      _ = gate.settle(false)
    }
    defer { limit.cancel() }
    guard await gate.isOpen() else { throw RevenueCatUserError() }
    return try await turn.value
  }

  /// Decided once: by the login, or by the time limit.
  private final class LoginGate {
    nonisolated deinit {}

    var isSettled: Bool { decision != nil }
    private var decision: Bool?
    private var waiting: CheckedContinuation<Bool, Never>?

    /// Returns whether the gate is open, which is the first decision.
    func settle(_ open: Bool) -> Bool {
      if decision == nil {
        decision = open
        waiting?.resume(returning: open)
        waiting = nil
      }
      return decision == true
    }

    func isOpen() async -> Bool {
      if let decision { return decision }
      return await withCheckedContinuation { waiting = $0 }
    }
  }

  /// Only in a turn.
  private func becomeRevenueCatUser(_ userID: String, started: Int) async -> Bool {
    guard started == clears else { return false }
    if !userID.isEmpty, !isRevenueCatUser(userID) {
      _ = try? await logInToRevenueCat(userID)
    }
    return await signedInUserID() == userID && isRevenueCatUser(userID) && started == clears
  }

  /// Leaves `configuredUserID` nil: what follows a login is `performRevenueCatLogin`'s. Only in a turn.
  private func logInToRevenueCat(_ userID: String) async throws -> CustomerInfo {
    configuredUserID = nil
    return try await revenueCat.logIn(userID)
  }

  /// Shows Pro from RevenueCat's or the store's word, before the server knows. `features` stays
  /// empty: those of a free context are locked, and without them `isFeatureAvailable` follows `isPro`.
  private func applyOptimisticPro(_ pro: PaidPro) {
    let entitlementLevel = pro.productID.hasPrefix("pro_") ? pro.productID : "pro"

    apply(
      BillingContextResponse(
        plan: entitlementLevel,
        entitlementLevel: entitlementLevel,
        isPremium: true,
        subscription: nil,
        features: [],
        usage: context?.usage ?? [],
        trialDaysRemaining: context?.trialDaysRemaining,
        isTrialActive: context?.isTrialActive ?? false,
        generatedAt: Date()
      )
    )
    UserDefaults.standard.set(pro.endsAt, forKey: Keys.unconfirmedProEndsAt)
  }

  func recordRestoreResult(
    foundActiveRevenueCatEntitlement: Bool,
    syncedContext: BillingContextResponse?
  ) {
    if let syncedContext {
      apply(syncedContext)
    }

    let restoredPremium = foundActiveRevenueCatEntitlement || syncedContext.map(Self.isPremiumContext) == true
    restoreStatusIsSuccess = restoredPremium
    restoreStatusMessage = restoredPremium
      ? "Purchases restored. Pro is active."
      : Constants.noActivePurchases
  }

  private func clearRestoreStatus() {
    restoreStatusMessage = nil
    restoreStatusIsSuccess = false
  }

  @MainActor
  static func defaultAppleSubscriptionManagementOpener() async throws -> Bool {
    let fallbackURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    if let scene = scenes.first(where: { $0.activationState == .foregroundActive })
        ?? scenes.first(where: { $0.activationState == .foregroundInactive }) {
      do {
        try await AppStore.showManageSubscriptions(in: scene)
        return true
      } catch {
        return await UIApplication.shared.open(fallbackURL)
      }
    }
    return await UIApplication.shared.open(fallbackURL)
  }

  private static let defaultSubscriptionDisclosure =
    "Payment will be charged to your Apple ID account. Subscription automatically renews unless it is canceled at least 24 hours before the end of the current period. Your account will be charged for renewal within 24 hours prior to the end of the current period. You can manage and cancel your subscriptions in your App Store account settings."

  private var selectedPlanFreeTrialDays: Int? {
    freeTrialDays(for: selectedPackage)
  }

  private static func trialDays(from period: RevenueCat.SubscriptionPeriod) -> Int {
    switch period.unit {
    case .day:
      return period.value
    case .week:
      return period.value * 7
    case .month:
      return period.value * 30
    case .year:
      return period.value * 365
    @unknown default:
      return period.value
    }
  }

  private static func subscriptionPeriodLabel(for product: StoreProduct) -> String {
    guard let period = product.subscriptionPeriod else { return "" }

    switch period.unit {
    case .day where period.value == 7:
      return "/wk"
    case .day:
      return "/\(period.value)d"
    case .week:
      return period.value == 1 ? "/wk" : "/\(period.value)wks"
    case .month:
      return period.value == 1 ? "/mo" : "/\(period.value)mo"
    case .year:
      return period.value == 1 ? "/yr" : "/\(period.value)yr"
    @unknown default:
      return ""
    }
  }

  /// Syncs the backend entitlement with bounded retry. The backend write is idempotent (entitlement
  /// upsert keyed on the user), so retries are safe. An expired token is refreshed once and retried
  /// immediately, mirroring the pattern in `redeemCoupon`. Throws only after all attempts fail.
  private func syncBackendEntitlement(started: Int, status: ProStatus, maxAttempts: Int = 3) async throws {
    let confirmed = confirmedPurchases
    if case .notActive = status, started == clears { endPendingPurchase() }
    var attempt = 0
    while true {
      do {
        try await restoreBackendEntitlement(started: started, confirmed: confirmed, status: status)
        return
      } catch where error is AuthSessionError || (error as? BillingHTTPClient.Error)?.isUnauthorized == true {
        // Refused with a new token too, or the session has ended.
        throw error
      } catch {
        attempt += 1
        if attempt >= maxAttempts { throw error }
        // 0.5s, 1s, 2s … bounded exponential backoff.
        let seconds = syncRetryDelay * pow(2.0, Double(attempt - 1))
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
      }
    }
  }

  /// Re-runs the backend sync if a prior purchase could not reach the backend. Safe to call on every
  /// app foreground; no-ops unless the pending flag is set and a user is signed in.
  func reconcilePendingBackendSyncIfNeeded() async {
    guard uiTestBillingTier == nil else { return }
    guard hasPendingBackendSync else { return }
    let started = clears
    let userID = await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !userID.isEmpty else { return }
    configureRevenueCat(userID: userID)
    // First, because this also sends RevenueCat a payment that it does not have yet.
    let status = await askRevenueCat()
    do {
      try await syncBackendEntitlement(started: started, status: status)
    } catch {
      // Leave the flag set; retry on the next foreground.
      if case .unknown = status, !isUnconfirmedProRunning { endUnconfirmedPro() }
    }
  }

  private var hasPendingBackendSync: Bool {
    UserDefaults.standard.bool(forKey: Keys.pendingBackendSync)
  }

  private func markPendingBackendSync() {
    UserDefaults.standard.set(true, forKey: Keys.pendingBackendSync)
  }

  private func clearPendingBackendSync() {
    UserDefaults.standard.removeObject(forKey: Keys.pendingBackendSync)
  }

  /// The user has paid. The app is Pro at once, and the sync is pending until the backend has it.
  private func recordPurchase(_ pro: PaidPro) {
    confirmedPurchases += 1
    applyOptimisticPro(pro)
    markPendingBackendSync()
  }

  /// A backend that does not answer only leaves the sync pending (see
  /// `reconcilePendingBackendSyncIfNeeded`), also when the app is closed during the sync.
  private func applyAndSyncPurchase(_ pro: PaidPro, started: Int) async {
    recordPurchase(pro)
    try? await syncBackendEntitlement(started: started, status: .active(pro))
  }

  /// RevenueCat says that nothing is active. Pro that was only its word ends here, also when the
  /// backend cannot be reached.
  private func endPendingPurchase() {
    clearPendingBackendSync()
    endUnconfirmedPro()
  }

  private func endUnconfirmedPro() {
    guard unconfirmedProEndsAt != nil else { return }
    context = nil
    for key in [Keys.entitlementLevel, Keys.isPro, Keys.generatedAt, Keys.unconfirmedProEndsAt] {
      UserDefaults.standard.removeObject(forKey: key)
    }
  }

  private var unconfirmedProEndsAt: Date? {
    UserDefaults.standard.object(forKey: Keys.unconfirmedProEndsAt) as? Date
  }

  private var isUnconfirmedProRunning: Bool {
    unconfirmedProEndsAt.map { $0 > now() } ?? false
  }

  /// An answer without the purchase does not replace one that is pending, unless RevenueCat says
  /// that it is not active, or cannot say and what was paid for is over.
  private func apply(_ context: BillingContextResponse, status: ProStatus) {
    guard hasPendingBackendSync, !Self.isPaidContext(context) else {
      apply(context)
      return
    }
    switch status {
    case let .active(pro):
      applyOptimisticPro(pro)
    case .unknown where isUnconfirmedProRunning:
      break
    case .unknown:
      apply(context)
    case .notActive:
      endPendingPurchase()
      apply(context)
    }
  }

  /// When RevenueCat cannot be reached, or still has another user, the store's word counts.
  private func askRevenueCat() async -> ProStatus {
    let confirmed = confirmedPurchases
    let userID = await signedInUserID()
    guard didConfigureRevenueCat, isRevenueCatUser(userID),
          let customerInfo = try? await revenueCat.fetchCustomerInfo() else {
      return await unfinishedPro(userID: userID).map(ProStatus.active) ?? .unknown
    }
    let status = await proStatus(of: customerInfo, userID: userID)
    guard isRevenueCatUser(userID), confirmed == confirmedPurchases else { return .unknown }
    return status
  }

  /// A payment that the store has and RevenueCat does not is no reason to say "not active". When
  /// RevenueCat's server is down, the SDK answers from all purchases of the Apple ID on the phone,
  /// whoever made them. That is not RevenueCat's word, and only the store's for this user counts.
  private func proStatus(of customerInfo: CustomerInfo, userID: String) async -> ProStatus {
    let isComputedOnDevice = customerInfo.entitlements.verification == .verifiedOnDevice
    if !isComputedOnDevice, let pro = Self.activePro(customerInfo) { return .active(pro) }
    return await unfinishedPro(userID: userID).map(ProStatus.active) ?? (isComputedOnDevice ? .unknown : .notActive)
  }

  /// What gives Pro now. After a change to a smaller plan that is still the old one.
  private static func activePro(_ customerInfo: CustomerInfo) -> PaidPro? {
    guard let pro = customerInfo.entitlements[Constants.entitlementID], pro.isActive else { return nil }
    guard let expirationDate = pro.expirationDate else {
      return PaidPro(productID: pro.productIdentifier, endsAt: .distantFuture)
    }
    // After a payment that failed, `isActive` counts with this date and `expirationDate` leaves it out.
    let gracePeriodEnd = customerInfo.subscriptionsByProductIdentifier[pro.productIdentifier]?.gracePeriodExpiresDate
    return PaidPro(productID: pro.productIdentifier, endsAt: max(expirationDate, gracePeriodEnd ?? expirationDate))
  }

  /// The payment that the store has taken, although the purchase ended with an error.
  private func charged(productID: String, userID: String, despite error: any Error) async -> PaidPro? {
    guard Self.canFollowAPayment(error) else { return nil }
    return await unfinishedPro(userID: userID, productID: productID)
  }

  /// Without RevenueCat's login, or without an approval, a purchase does not get as far as a payment.
  private static func canFollowAPayment(_ error: any Error) -> Bool {
    !(error is RevenueCatUserError) && (error as? ErrorCode) != .paymentPendingError
  }

  /// The subscription that this user has paid for, that still runs and that RevenueCat has not
  /// confirmed. Every subscription gives Pro. Without the user's token it could be anybody's who uses
  /// this Apple ID.
  private func unfinishedPro(userID: String, productID: String? = nil) async -> PaidPro? {
    guard let token = UUID(uuidString: userID) else { return nil }
    return await revenueCat.unfinishedPurchases()
      .filter { $0.appAccountToken == token && (productID == nil || $0.productID == productID) }
      .compactMap { purchase in purchase.expirationDate.map { PaidPro(productID: purchase.productID, endsAt: $0) } }
      .filter { $0.endsAt > now() }
      .max { $0.endsAt < $1.endsAt }
  }

  private func signedInUserID() async -> String {
    await sessionStore.currentUserID.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Nobody signed in goes with an anonymous RevenueCat user. The case of the id counts, for
  /// RevenueCat and for the backend that looks the purchase up by it.
  private func isRevenueCatUser(_ userID: String) -> Bool {
    userID.isEmpty ? revenueCat.isAnonymous : revenueCat.appUserID == userID
  }

  /// A refusal here does not sign the user out.
  private func authorized<T: Sendable>(_ operation: (BillingHTTPClient) async throws -> T) async throws -> T {
    try await authSessionManager.authorized(
      endsSession: false,
      isRefused: { ($0 as? BillingHTTPClient.Error)?.isUnauthorized == true }
    ) { token in
      try await operation(billingClientFactory(environmentManager.current.apiBaseUrl, token))
    }
  }

  private func openAppleSubscriptionManagementOrSetError() async {
    do {
      if try await appleSubscriptionManagementOpener() {
        return
      }
    } catch {}
    errorMessage = "Could not open subscription management. Please try again."
  }

  private func apply(_ context: BillingContextResponse) {
    self.context = context
    UserDefaults.standard.removeObject(forKey: Keys.unconfirmedProEndsAt)
    UserDefaults.standard.set(context.entitlementLevel, forKey: Keys.entitlementLevel)
    UserDefaults.standard.set(Self.isPremiumContext(context), forKey: Keys.isPro)
    UserDefaults.standard.set(context.generatedAt, forKey: Keys.generatedAt)
  }

  private static func isPremiumContext(_ context: BillingContextResponse) -> Bool {
    context.isPremium || context.entitlementLevel == "pro" || context.entitlementLevel.hasPrefix("pro_")
  }

  /// Pro that was paid for. A free trial is Pro too, and says nothing about a purchase.
  private static func isPaidContext(_ context: BillingContextResponse) -> Bool {
    isPremiumContext(context) && context.entitlementLevel != "temporary"
  }

  private var selectedPlanDisplayName: String {
    Self.planDisplayName(for: selectedProductID).replacingOccurrences(of: " Plan", with: "")
  }

  static func planDisplayName(for productID: String) -> String {
    switch productID {
    case Constants.annualProductID, Constants.legacyAnnualProductID:
      return "Annual Plan"
    case Constants.monthlyProductID:
      return "Monthly Plan"
    case Constants.weeklyProductID:
      return "Weekly Plan"
    case "free":
      return "Free Plan"
    case "pro":
      return "Pro"
    default:
      return "Pro"
    }
  }

  private static func fallbackPlanOptions(currentPlan: String, isPremium: Bool) -> [BillingPlanOptionDTO] {
    let currentRank = planRank(currentPlan)
    return [
      makePlanOption(productID: Constants.weeklyProductID, displayName: "Weekly", interval: "weekly", rank: 1, currentRank: currentRank, isPremium: isPremium, badge: nil),
      makePlanOption(productID: Constants.monthlyProductID, displayName: "Monthly", interval: "monthly", rank: 2, currentRank: currentRank, isPremium: isPremium, badge: "Better value"),
      makePlanOption(productID: Constants.annualProductID, displayName: "Annual", interval: "annual", rank: 3, currentRank: currentRank, isPremium: isPremium, badge: "Best value"),
    ]
  }

  private static func makePlanOption(
    productID: String,
    displayName: String,
    interval: String,
    rank: Int,
    currentRank: Int,
    isPremium: Bool,
    badge: String?
  ) -> BillingPlanOptionDTO {
    let changeKind: String
    if rank == currentRank {
      changeKind = "current"
    } else if !isPremium {
      changeKind = "subscribe"
    } else if currentRank > 0, rank > currentRank {
      changeKind = "upgrade"
    } else if currentRank > 0, rank < currentRank {
      changeKind = "downgrade"
    } else {
      changeKind = "subscribe"
    }
    return BillingPlanOptionDTO(
      productId: productID,
      plan: productID,
      displayName: displayName,
      interval: interval,
      rank: rank,
      badge: badge,
      isCurrent: changeKind == "current",
      changeKind: changeKind
    )
  }

  private static func normalizedPlanOption(_ option: BillingPlanOptionDTO) -> BillingPlanOptionDTO {
    let productID = normalizedProductID(option.productId)
    let plan = normalizedProductID(option.plan)
    guard productID != option.productId || plan != option.plan else {
      return option
    }
    return BillingPlanOptionDTO(
      productId: productID,
      plan: plan,
      displayName: option.displayName,
      interval: option.interval,
      rank: option.rank,
      badge: option.badge,
      isCurrent: option.isCurrent,
      changeKind: option.changeKind
    )
  }

  private static func normalizedProductID(_ productID: String) -> String {
    productID == Constants.legacyAnnualProductID ? Constants.annualProductID : productID
  }

  private static func planRank(_ plan: String) -> Int {
    switch plan {
    case Constants.weeklyProductID:
      return 1
    case Constants.monthlyProductID:
      return 2
    case Constants.annualProductID, Constants.legacyAnnualProductID:
      return 3
    default:
      return 0
    }
  }

  private func loadCachedEntitlement() {
    guard UserDefaults.standard.object(forKey: Keys.isPro) != nil else { return }
  }

  private static func normalizedUITestBillingTier() -> String? {
    // UI-test billing overrides must never ship in release builds.
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-ui_test_pro_user") {
      return "pro"
    }
    guard let raw = ProcessInfo.processInfo.billingArgumentValue(for: "-ui_test_billing_tier") else {
      return nil
    }
    let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard ["free", "trial", "trial_expired", "pro"].contains(normalized) else { return nil }
    return normalized
    #else
    return nil
    #endif
  }

  private func applyUITestBillingContextIfNeeded() {
    guard let uiTestBillingTier else { return }
    apply(Self.makeUITestBillingContext(tier: uiTestBillingTier))
  }

  private static func makeUITestBillingContext(tier: String) -> BillingContextResponse {
    let isPaid = tier == "trial" || tier == "pro"
    // A trial_expired tester is a free user who previously had a trial.
    let entitlementLevel = tier == "trial" ? "temporary" : (tier == "trial_expired" ? "free" : tier)
    return BillingContextResponse(
      plan: entitlementLevel,
      entitlementLevel: entitlementLevel,
      isPremium: isPaid,
      subscription: nil,
      features: makeUITestFeatures(available: isPaid),
      usage: makeUITestUsage(hasFreeLimits: !isPaid),
      trialDaysRemaining: tier == "trial" ? 7 : nil,
      isTrialActive: tier == "trial",
      trialExpired: tier == "trial_expired",
      generatedAt: Date()
    )
  }

  private static func makeUITestFeatures(available paidFeaturesAvailable: Bool) -> [BillingFeatureDTO] {
    let proOnlyKeys = Set([
      "broker_sync",
      "valuation_cases",
      "target_alerts",
      "household_partner",
      "recurring_templates",
      "year_overview",
      "smart_suggestions",
      "reports",
      "statistics",
      "market_fundamentals",
      "advanced_research",
      "peer_comparison",
      "earnings_text",
    ])
    let keys = [
      "broker_sync",
      "portfolio_lists",
      "holdings",
      "watchlist_items",
      "valuation_cases",
      "csv_imports",
      "target_alerts",
      "report_generations",
      "expense_planner",
      "household_partner",
      "recurring_templates",
      "year_overview",
      "smart_suggestions",
      "reports",
      "statistics",
      "market_fundamentals",
      "advanced_research",
      "peer_comparison",
      "earnings_text",
    ]
    return keys.map { key in
      let available = !proOnlyKeys.contains(key) || paidFeaturesAvailable
      return BillingFeatureDTO(
        key: key,
        title: key.replacingOccurrences(of: "_", with: " ").capitalized,
        available: available,
        requiredPlan: available ? nil : "pro",
        reason: available ? nil : "Upgrade to Pro to use this feature.",
        limit: nil,
        used: nil,
        remaining: nil
      )
    }
  }

  private static func makeUITestUsage(hasFreeLimits: Bool) -> [BillingUsageDTO] {
    [
      BillingUsageDTO(key: "portfolio_lists", used: 0, limit: hasFreeLimits ? 1 : nil, remaining: hasFreeLimits ? 1 : nil, periodStart: nil),
      BillingUsageDTO(key: "holdings", used: 0, limit: hasFreeLimits ? 5 : nil, remaining: hasFreeLimits ? 5 : nil, periodStart: nil),
      BillingUsageDTO(key: "watchlist_items", used: 0, limit: hasFreeLimits ? 10 : nil, remaining: hasFreeLimits ? 10 : nil, periodStart: nil),
      BillingUsageDTO(key: "csv_imports", used: 0, limit: hasFreeLimits ? 1 : nil, remaining: hasFreeLimits ? 1 : nil, periodStart: Date()),
      BillingUsageDTO(key: "report_generations", used: 0, limit: hasFreeLimits ? 10 : nil, remaining: hasFreeLimits ? 10 : nil, periodStart: Date()),
    ]
  }
}

private extension ProcessInfo {
  func billingArgumentValue(for name: String) -> String? {
    guard let index = arguments.firstIndex(of: name) else {
      return nil
    }
    let valueIndex = arguments.index(after: index)
    guard arguments.indices.contains(valueIndex) else {
      return nil
    }
    return arguments[valueIndex]
  }
}
