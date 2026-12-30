import RevenueCat

/// The RevenueCat calls that `BillingManager` makes, so that tests can answer them.
@MainActor
protocol RevenueCatClient {
  /// Only after `configure`, like everything below.
  var appUserID: String { get }
  var isAnonymous: Bool { get }

  func configure(apiKey: String, appUserID: String?)
  func logIn(_ userID: String) async throws -> CustomerInfo
  func customerInfo() async throws -> CustomerInfo
  func offerings() async throws -> Offerings
  func purchase(_ package: Package) async throws -> (customerInfo: CustomerInfo, userCancelled: Bool)
  func restorePurchases() async throws -> CustomerInfo
}

@MainActor
struct LiveRevenueCatClient: RevenueCatClient {
  var appUserID: String { Purchases.shared.appUserID }
  var isAnonymous: Bool { Purchases.shared.isAnonymous }

  func configure(apiKey: String, appUserID: String?) {
    Purchases.configure(withAPIKey: apiKey, appUserID: appUserID)
  }

  func logIn(_ userID: String) async throws -> CustomerInfo {
    try await Purchases.shared.logIn(userID).customerInfo
  }

  func customerInfo() async throws -> CustomerInfo {
    try await Purchases.shared.customerInfo()
  }

  func offerings() async throws -> Offerings {
    try await Purchases.shared.offerings()
  }

  func purchase(_ package: Package) async throws -> (customerInfo: CustomerInfo, userCancelled: Bool) {
    let result = try await Purchases.shared.purchase(package: package)
    return (result.customerInfo, result.userCancelled)
  }

  func restorePurchases() async throws -> CustomerInfo {
    try await Purchases.shared.restorePurchases()
  }
}
