import Foundation

enum AutomationNavigationDestination: Identifiable, Hashable {
  case smartScreen(String?)
  /// The automation rules (Pro).
  case rebalancing(String?)
  /// A drift alert's portfolio: targets, drift and the alert itself (free).
  case allocationDrift(String?)

  var id: String {
    switch self {
    case let .smartScreen(id): "smart-screen-\(id ?? "")"
    case let .rebalancing(id): "rebalancing-\(id ?? "")"
    case let .allocationDrift(id): "allocation-drift-\(id ?? "")"
    }
  }

  var requiresPro: Bool {
    switch self {
    case .smartScreen, .rebalancing: true
    case .allocationDrift: false
    }
  }

  /// What an `openPortfolioFromPushNotification` post names.
  init?(pushDestination: String?, id: String?) {
    switch pushDestination {
    case "watchlist_screen": self = .smartScreen(id)
    case "rebalancing": self = .rebalancing(id)
    case "allocation_drift": self = .allocationDrift(id)
    default: return nil
    }
  }

  /// What a Today item opens on Wealth, beyond the tab itself.
  init?(todayRequest: NavigationRequest) {
    guard case let .rebalancing(portfolioID) = todayRequest else { return nil }
    self = .allocationDrift(portfolioID)
  }
}

extension Notification.Name {
  static let portfolioDataDidChange = Notification.Name("portfolioDataDidChange")
  static let stalePositionPurged = Notification.Name("stalePositionPurged")
  static let openStockFromPushNotification = Notification.Name("openStockFromPushNotification")
  static let openPortfolioFromPushNotification = Notification.Name("openPortfolioFromPushNotification")
  static let openTaxFromPushNotification = Notification.Name("openTaxFromPushNotification")
  static let openBudgetFromPushNotification = Notification.Name("openBudgetFromPushNotification")
  static let openThesisWatchFromPushNotification = Notification.Name("openThesisWatchFromPushNotification")
}

extension Notification {
  /// `userInfo` key naming the portfolio an import wrote into.
  static let portfolioListIdKey = "portfolioListId"

  /// The portfolio an import went into, when the poster named one.
  var importedPortfolioListId: String? {
    userInfo?[Self.portfolioListIdKey] as? String
  }
}
