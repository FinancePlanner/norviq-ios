import Foundation
import StockPlanShared

/// What Today says about the holdings Cadence reads as low: the deepest zone
/// that has any, by name, and how many sit in the other two. Built on
/// `CadenceZonesModel`, so Today and the Cadence list cannot disagree.
nonisolated struct TodayCadenceSignal: Equatable, Sendable {
  struct Count: Equatable, Sendable {
    let kind: CadenceZoneKind
    let count: Int
  }

  /// The zones worth a card. Steady and above are not news.
  static let zones: [CadenceZoneKind] = [.x4, .x3, .x2]
  /// More names than this become "+2".
  static let maxNames = 3

  let kind: CadenceZoneKind
  /// Every holding in `kind`, in the list's order.
  let symbols: [String]
  /// What the zone means, in the app's words. Nil when the named holdings
  /// don't share one meaning, or a safety check moved one of them.
  let explanation: String?
  /// The shallower zones that have holdings too, deepest first.
  let others: [Count]

  /// Nil when no holding is in one of `zones`.
  init?(items: [CadenceListItemDTO]) {
    let sections = CadenceZonesModel(items: items).sections.filter { Self.zones.contains($0.kind) }
    guard let deepest = sections.first else { return nil }
    kind = deepest.kind
    symbols = deepest.rows.map(\.symbol)
    let meanings = Set(deepest.rows.map(\.explanation))
    explanation = meanings.count == 1 ? meanings.first ?? nil : nil
    others = sections.dropFirst().map { Count(kind: $0.kind, count: $0.rows.count) }
  }

  /// "ASTS, TE", or "AMD, ASTS, NVDA +2".
  var names: String {
    let shown = symbols.prefix(Self.maxNames).joined(separator: ", ")
    let hidden = symbols.count - Self.maxNames
    return hidden > 0 ? "\(shown) +\(hidden)" : shown
  }

  /// "2 holdings in the 4x zone: ASTS, TE"
  var headline: String {
    String(localized: "\(symbols.count) holdings in the \(CadenceZoneStyle.of(kind).title) zone: \(names)")
  }

  /// "Also 1 in 3x, 2 in 2x"; nil when every one is in `kind`.
  var othersLine: String? {
    guard !others.isEmpty else { return nil }
    let counts = others.map { String(localized: "\($0.count) in \(CadenceZoneStyle.of($0.kind).title)") }
    return String(localized: "Also \(counts.joined(separator: ", "))")
  }
}
