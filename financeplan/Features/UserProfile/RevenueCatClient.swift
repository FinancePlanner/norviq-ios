import Foundation
import RevenueCat
import StoreKit

/// A payment that the store has verified and RevenueCat has not confirmed. The SDK finishes it
/// once it has, and sends it again until then.
struct UnfinishedPurchase: Sendable {
  let productID: String
  /// RevenueCat's user at the start of the payment, if the id is a UUID. The SDK sets it.
  let appAccountToken: UUID?
  /// Nil for anything but a subscription.
  let expirationDate: Date?
}

/// The RevenueCat calls that `BillingManager` makes, so that tests can answer them.
@MainActor
protocol RevenueCatClient {
  /// Only after `configure`, like everything below.
  var appUserID: String { get }
  var isAnonymous: Bool { get }

  func configure(apiKey: String, appUserID: String?)
  func logIn(_ userID: String) async throws -> CustomerInfo
  /// Asks RevenueCat's server, never the cache. The SDK sends an unfinished purchase first, and
  /// answers without it if that fails.
  func fetchCustomerInfo() async throws -> CustomerInfo
  func unfinishedPurchases() async -> [UnfinishedPurchase]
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

  func fetchCustomerInfo() async throws -> CustomerInfo {
    try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent)
  }

  func unfinishedPurchases() async -> [UnfinishedPurchase] {
    var purchases: [UnfinishedPurchase] = []
    for await case let .verified(transaction) in StoreKit.Transaction.unfinished
    where transaction.revocationDate == nil && !transaction.isUpgraded {
      purchases.append(
        UnfinishedPurchase(
          productID: transaction.productID, appAccountToken: transaction.appAccountToken,
          expirationDate: transaction.expirationDate
        )
      )
    }
    return purchases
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
