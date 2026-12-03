import Foundation

/// What a focus item opens.
nonisolated enum TodayLink: Equatable, Sendable {
  /// A tab (and path) the shell lands.
  case navigate(NavigationRequest)
  /// The guided step a setup item names.
  case startGuided(GuidedStartStep)
  /// The earnings calendar, presented from Today. Wealth has no Earnings
  /// segment any more; the calendar is the same screen Wealth presents.
  case earningsCalendar
}

/// Where a focus item leads on iOS (plan "Focus rules", iOS link targets).
nonisolated enum TodayLinks {
  /// - Parameter alertPortfolio: the portfolio an alert belongs to, so
  ///   Rebalancing opens on it.
  /// - Returns: nil for a setup item naming no known step.
  static func link(
    for item: FocusItem, alertPortfolio: (String) -> String? = { _ in nil }
  ) -> TodayLink? {
    switch item.kind {
    case .budget: .navigate(.budget)
    case .goals: .navigate(.goals)
    case .rebalance: .navigate(.rebalancing(portfolioID: item.params.alertId.flatMap(alertPortfolio)))
    case .earnings: .earningsCalendar
    case .setup: item.params.step.flatMap(GuidedStartStep.init(rawValue:)).map(TodayLink.startGuided)
    }
  }
}
