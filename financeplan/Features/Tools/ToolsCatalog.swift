import Foundation

/// The tools the hub lists, and the screens it can open. A separate route from
/// `PortfolioRootRoute` so the hub works on any stack, not only Portfolio's.
enum ToolsRoute: Hashable {
  case hub
  case grow
  case retire
  case terminalPositions
  case simulator
  case rebalancingRules
  /// The Cadence zones list, and one stock's Cadence tab opened from it.
  case cadence
  case cadenceStock(symbol: String, isHeld: Bool)
}

struct ToolEntry: Identifiable {
  let route: ToolsRoute
  let title: String
  let question: String
  let systemImage: String
  let requiresPro: Bool
  /// A product name ("Cadence") is shown as written, never looked up: the
  /// catalog's "Cadence" key is another feature's word for frequency.
  var isProperName = false

  var id: ToolsRoute { route }

  /// `tools.row.<name>` for UI tests.
  var accessibilityID: String {
    switch route {
    case .grow: "tools.row.grow"
    case .retire: "tools.row.retire"
    case .terminalPositions: "tools.row.terminalPositions"
    case .simulator: "tools.row.simulator"
    case .rebalancingRules: "tools.row.rebalancingRules"
    case .cadence: "tools.row.cadence"
    case .hub, .cadenceStock: "tools.row.other"
    }
  }
}

enum ToolsCatalog {
  /// Titles are the destination table's names, the same titles the screens
  /// show; icons match `PortfolioRoot`'s. Dividends stays out until its
  /// server-side numbers are real.
  static let entries: [ToolEntry] = [
    ToolEntry(
      route: .grow,
      title: "Grow",
      question: "How much will I have in X years?",
      systemImage: "chart.line.uptrend.xyaxis",
      requiresPro: false
    ),
    ToolEntry(
      route: .cadence,
      title: "Cadence",
      question: "Where does each stock sit?",
      systemImage: "metronome",
      requiresPro: false,
      isProperName: true
    ),
    ToolEntry(
      route: .retire,
      title: "Retirement",
      question: "How much do I need to retire?",
      systemImage: "beach.umbrella",
      requiresPro: false
    ),
    ToolEntry(
      route: .terminalPositions,
      title: "Terminal sizing",
      question: "How many shares does my target position take?",
      systemImage: "scope",
      requiresPro: false
    ),
    ToolEntry(
      route: .simulator,
      title: "Simulator",
      question: "What would a different portfolio look like?",
      systemImage: "slider.horizontal.below.square.filled.and.square",
      requiresPro: false
    ),
    ToolEntry(
      route: .rebalancingRules,
      title: "Rebalancing rules",
      question: "How far has my portfolio drifted?",
      systemImage: "scale.3d",
      requiresPro: true
    ),
  ]

  /// The entries the hub shows: Cadence only while it is on for this account.
  static func visibleEntries(cadenceAvailable: Bool) -> [ToolEntry] {
    entries.filter { cadenceAvailable || $0.route != .cadence }
  }
}
