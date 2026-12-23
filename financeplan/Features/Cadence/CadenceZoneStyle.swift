import StockPlanShared
import SwiftUI

/// How one Cadence zone looks: its words, its colour, and whether it gets the
/// gold treatment. Zones always show their word (and multiplier), never
/// colour alone. Gold marks the two deepest zones only (4x and 3x); it is
/// emphasis, not "profit" (DESIGN.md, The Gold Is Not Money Rule).
nonisolated struct CadenceZoneStyle: Equatable, Sendable {
  /// The zone word as a catalogue key ("4x", "Steady", "Extended", …).
  let titleKey: String
  /// "4x" … "1x"; Extended and Very extended keep the baseline ("1x", Gate G1,
  /// 2026-12-23); empty when there is no zone.
  let multiplierText: String
  /// The colour set in Assets.xcassets/Theme, generated from tokens.json.
  let colorName: String
  let isGolden: Bool

  var title: String { String(localized: String.LocalizationValue(titleKey)) }
  var color: Color { Color(colorName, bundle: .main) }
  var accessibilityLabel: String { String(localized: "Zone: \(title)") }

  /// Pass the reading's `cappedZone`, never `zone`: a guarded stock must not
  /// show the gold of a zone the guard took away.
  static func of(_ kind: CadenceZoneKind) -> CadenceZoneStyle {
    switch kind {
    case .x4: return .init(titleKey: "4x", multiplierText: "4x", colorName: "VigilCadenceX4", isGolden: true)
    case .x3: return .init(titleKey: "3x", multiplierText: "3x", colorName: "VigilCadenceX3", isGolden: true)
    case .x2: return .init(titleKey: "2x", multiplierText: "2x", colorName: "VigilCadenceX2", isGolden: false)
    case .steady: return .init(titleKey: "Steady", multiplierText: "1x", colorName: "VigilCadenceSteady", isGolden: false)
    case .extended: return .init(titleKey: "Extended", multiplierText: "1x", colorName: "VigilCadenceExtended", isGolden: false)
    case .veryExtended:
      return .init(titleKey: "Very extended", multiplierText: "1x", colorName: "VigilCadenceVeryExtended", isGolden: false)
    case .insufficient, .unknown:
      return .init(titleKey: "Not enough history", multiplierText: "", colorName: "VigilCadenceSteady", isGolden: false)
    }
  }
}
