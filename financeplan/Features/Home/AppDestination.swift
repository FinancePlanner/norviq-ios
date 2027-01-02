import Foundation

/// A screen pushed inside one of the five tabs, from a hub or a deep link.
nonisolated enum AppDestination: Hashable, CaseIterable, Sendable {
  // More > Intelligence
  case insights, reports, chartBuilder
  // More > Community
  case friends, groups, boards
  // More > Account
  case settings, brokers
  // Plan
  case goals, netWorthForecast, retirement, scenarios, simulator, grow, tax
  // Wealth
  case portfolios, smartScreens, rebalancingRules, terminalSizing, crypto
  case compareCompanies, retailSentiment
  // Today
  case economy, notifications
}
