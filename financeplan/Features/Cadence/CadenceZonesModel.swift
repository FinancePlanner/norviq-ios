import Foundation
import StockPlanShared

/// The zones list: held or watched symbols grouped by the zone they sit in
/// now, deepest first. Symbols without a reading are listed apart.
nonisolated struct CadenceZonesModel: Equatable, Sendable {
  struct Row: Equatable, Sendable, Identifiable {
    var id: String { symbol }
    let symbol: String
    /// From `cappedZone` of the forming reading, else the confirmed one.
    let kind: CadenceZoneKind
    let close: Double?
    let basisLabel: String?
    /// "Last month closed in 2x", or "Updating" for a symbol with no reading.
    let note: String?
    /// What the zone means: "Low against its own price trend". Nil when
    /// unranked, or when a guard moved the zone.
    let explanation: String?
    /// An unranked stock has no zone to share.
    var canShare: Bool { kind != .insufficient }
  }

  struct Section: Equatable, Sendable, Identifiable {
    var id: CadenceZoneKind { kind }
    let kind: CadenceZoneKind
    /// 4x and 3x: the section header gets the gold chip.
    let isGolden: Bool
    let rows: [Row]
  }

  /// Unknown zones (from a newer server) join "Not enough history".
  static let order: [CadenceZoneKind] = [.x4, .x3, .x2, .steady, .extended, .veryExtended, .insufficient]

  let sections: [Section]
  let pending: [Row]

  var isEmpty: Bool { sections.isEmpty && pending.isEmpty }
  var canShare: Bool { sections.contains { $0.rows.contains(where: \.canShare) } }

  init(items: [CadenceListItemDTO]) {
    var grouped: [CadenceZoneKind: [Row]] = [:]
    var pending: [Row] = []
    for item in items {
      guard item.status != "pending", let reading = item.forming ?? item.confirmed else {
        pending.append(
          Row(
            symbol: item.symbol, kind: .insufficient, close: nil, basisLabel: nil,
            note: String(localized: "Updating"), explanation: nil
          )
        )
        continue
      }
      let kind = reading.cappedZone == .unknown ? .insufficient : reading.cappedZone
      var note: String?
      if item.forming != nil, let confirmed = item.confirmed, confirmed.cappedZone != reading.cappedZone {
        note = CadenceStockTabModel.closedIn(CadenceZoneStyle.of(confirmed.cappedZone).title, timeframe: "M")
      }
      let isValuation = reading.basis == "valuation"
      grouped[kind, default: []].append(
        Row(
          symbol: item.symbol, kind: kind, close: reading.close,
          basisLabel: isValuation ? String(localized: "On valuation") : String(localized: "Based on price trend"),
          note: note, explanation: CadenceStockTabModel.explanation(reading, isValuation: isValuation)
        )
      )
    }
    sections = Self.order.compactMap { kind in
      guard let rows = grouped[kind], !rows.isEmpty else { return nil }
      return Section(
        kind: kind, isGolden: CadenceZoneStyle.of(kind).isGolden, rows: rows.sorted { $0.symbol < $1.symbol }
      )
    }
    self.pending = pending.sorted { $0.symbol < $1.symbol }
  }
}
