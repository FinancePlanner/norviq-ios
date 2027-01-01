import SwiftUI

/// Something that asks the shell to go somewhere: a deep link, a push, a card.
nonisolated enum NavigationRequest: Equatable, Sendable {
  case stock(symbol: String)
  case portfolio(automation: String?)
  case tax
  case budget
  case thesisWatch
  case social(inviteCode: String?, section: String?)
  case boardPost
  case groups
  case marketBrief
  /// A market mood push or link: Wealth › Markets, where its card is.
  case marketMood
  /// Wealth › Cadence on the holdings (Today's card).
  case cadence
  case crypto
  case reports
  case insights
  case settings
  /// Plan › Goals (a Today focus item).
  case goals
  /// A drift alert's targets and drift, on the alert's portfolio when known.
  case rebalancing(portfolioID: String?)
}

/// A tab plus the screens pushed on top of its root.
nonisolated struct NavigationTarget: Equatable, Sendable {
  let tab: AppTab
  let path: [AppDestination]
  /// Set for every Wealth target: the tab keeps the segment it was left on, so
  /// a request that names none would land on the wrong screen.
  var segment: WealthSegment?
}

/// The one place that maps a request to a tab and a path. It decides only
/// where to land; side effects (pending symbol, boards viewer, brief router,
/// pending groups link) stay with the caller.
nonisolated enum NavigationResolver {
  /// - Returns: `nil` when the request needs a feature that is switched off.
  static func target(
    for request: NavigationRequest, groupsEnabled: Bool, socialEnabled: Bool
  ) -> NavigationTarget? {
    switch request {
    case .stock, .portfolio, .thesisWatch, .rebalancing:
      NavigationTarget(tab: .wealth, path: [], segment: .portfolio)
    case .crypto:
      NavigationTarget(tab: .wealth, path: [.crypto], segment: .portfolio)
    case .cadence:
      NavigationTarget(tab: .wealth, path: [], segment: .cadence)
    case .budget:
      NavigationTarget(tab: .money, path: [])
    case .tax:
      NavigationTarget(tab: .plan, path: [.tax])
    case .goals:
      NavigationTarget(tab: .plan, path: [.goals])
    case .marketBrief:
      NavigationTarget(tab: .today, path: [])
    case .marketMood:
      NavigationTarget(tab: .wealth, path: [], segment: .markets)
    case .social:
      socialEnabled ? NavigationTarget(tab: .more, path: [.friends]) : nil
    case .groups:
      groupsEnabled ? NavigationTarget(tab: .more, path: [.groups]) : nil
    case .boardPost:
      NavigationTarget(tab: .more, path: [.boards])
    case .reports:
      NavigationTarget(tab: .more, path: [.reports])
    case .insights:
      NavigationTarget(tab: .more, path: [.insights])
    case .settings:
      NavigationTarget(tab: .more, path: [.settings])
    }
  }
}

nonisolated extension NavigationTarget {
  /// The tab's path once this target lands on it, `current` being what is
  /// open there now. Whatever else is open is replaced, but a tab already on
  /// the target keeps what sits above it: Groups and Friends take their
  /// pending link from there, and Groups moves its own part of the path.
  /// Replacing it would pop the open group mid-link.
  func path(replacing current: NavigationPath) -> NavigationPath {
    let landing = NavigationPath(path)
    guard !path.isEmpty, current.count >= path.count else { return landing }
    var base = current
    base.removeLast(current.count - path.count)
    return base == landing ? current : landing
  }
}
