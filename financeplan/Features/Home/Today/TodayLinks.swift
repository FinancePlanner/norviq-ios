import Foundation

/// Where a focus item leads on iOS (plan "Focus rules", iOS link targets).
/// The shell lands the request; setup starts its guided step instead.
nonisolated enum TodayLinks {
  /// - Parameter alertPortfolio: the portfolio an alert belongs to, so
  ///   Rebalancing opens on it.
  /// - Returns: nil for setup, which navigates nowhere.
  static func request(
    for item: FocusItem, alertPortfolio: (String) -> String? = { _ in nil }
  ) -> NavigationRequest? {
    switch item.kind {
    case .budget: .budget
    case .goals: .goals
    case .rebalance: .rebalancing(portfolioID: item.params.alertId.flatMap(alertPortfolio))
    // Wealth has no Earnings segment any more: its root carries the Earnings
    // calendar row, and the calendar sheet is private to PortfolioScreen.
    case .earnings: .portfolio(automation: nil)
    case .setup: nil
    }
  }

  /// The guided step a setup item starts.
  static func setupStep(_ item: FocusItem) -> GuidedStartStep? {
    guard item.kind == .setup, let step = item.params.step else { return nil }
    return GuidedStartStep(rawValue: step)
  }
}
