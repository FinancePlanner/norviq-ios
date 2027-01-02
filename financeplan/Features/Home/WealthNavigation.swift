import Observation
import StockPlanShared
import SwiftUI

/// The three parts of the Wealth tab, in order.
nonisolated enum WealthSegment: String, CaseIterable, Identifiable, Sendable {
  case portfolio, cadence, markets

  var id: String { rawValue }

  /// "Cadence" is the product name: never looked up in the catalog, where the
  /// same key means frequency.
  var title: Text {
    switch self {
    case .portfolio: Text("Portfolio")
    case .cadence: Text(verbatim: CadenceZonesScreen.name)
    case .markets: Text("Markets")
    }
  }

  /// Cadence is left out while the server has it off for this account.
  static func visible(showsCadence: Bool) -> [WealthSegment] {
    allCases.filter { showsCadence || $0 != .cadence }
  }

  /// The Dip Finder's row is on the Cadence segment; without that segment, the
  /// portfolio's menu has it. Never both.
  static func menuHoldsDipFinder(showsCadence: Bool) -> Bool {
    !visible(showsCadence: showsCadence).contains(.cadence)
  }

  /// The segment to draw: one that is switched off falls back to Portfolio.
  func resolved(showsCadence: Bool) -> WealthSegment {
    Self.visible(showsCadence: showsCadence).contains(self) ? self : .portfolio
  }
}

/// Where the Wealth tab is: its segment, and what is pushed above it. Owned
/// by the shell, so a push or link can land on a segment; shared through the
/// environment, so a card on one segment can open another.
@MainActor
@Observable
final class WealthNavigation {
  nonisolated deinit {}

  var segment: WealthSegment = .portfolio
  var path = NavigationPath()
  /// Holdings or Watchlist on the Cadence segment.
  var cadenceScope: CadenceListScope = .holdings

  /// Lands on a segment's own screen, with nothing above it.
  func show(_ segment: WealthSegment) {
    path = NavigationPath()
    self.segment = segment
  }

  /// Opens a page as the only one above the segment. One assignment: a stack
  /// emptied first and filled a moment later draws a blank page.
  func open(_ page: some Hashable) {
    var path = NavigationPath()
    path.append(page)
    self.path = path
  }
}
