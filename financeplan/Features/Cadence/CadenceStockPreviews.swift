#if DEBUG
import StockPlanShared
import SwiftUI

/// Made-up details for previews and screenshots. Prices are synthetic, not
/// any real stock's history.
enum CadenceStockPreviewData {
  static let rules = CadenceRulesDTO(
    version: 2, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "valuation"
  )

  /// Ten years of month-ends on a wave around a rising trend; each month's
  /// zone comes from where the wave sits.
  static func history(months: Int = 120, endClose: Double, endZone: CadenceZoneKind) -> [CadenceHistoryPointDTO] {
    // Scaled so the last month-end is the forming close the headline shows.
    let raw = { (i: Int) in (1 + Double(i) / 90) * (1 + 0.22 * sin(Double(i) / 7)) }
    let base = endClose / raw(months - 1)
    return (0..<months).map { i in
      let year = 2016 + (i + 11) / 12
      let month = (i + 11) % 12 + 1
      let days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
      let wave = sin(Double(i) / 7)
      let close = base * raw(i)
      let zone: CadenceZoneKind = i == months - 1 ? endZone
        : wave < -0.9 ? .x3 : wave < -0.6 ? .x2 : wave > 0.92 ? .extended : .steady
      return CadenceHistoryPointDTO(
        periodEnd: String(format: "%04d-%02d-%02d", year, month, days), close: close, trend: nil,
        zone: zone, touchZone: nil, basis: "valuation"
      )
    }
  }

  static func reading(
    _ zone: CadenceZoneKind,
    close: Double,
    percentile: Double,
    basis: String = "valuation",
    capped: CadenceZoneKind? = nil,
    guardReason: String? = nil,
    guardChecked: Bool = true,
    trendZone: CadenceZoneKind = .steady
  ) -> CadenceZoneDTO {
    CadenceZoneDTO(
      zone: zone, cappedZone: capped ?? zone, multiplier: 1, guardReason: guardReason,
      guardChecked: guardChecked, periodEnd: "2026-11-30", asOf: "2026-12-18", close: close, trend: nil,
      distance: nil, percentile: percentile, sampleCount: basis == "valuation" ? 120 : 180, touchZone: nil,
      ruleVersion: 2, basis: basis, trendZone: trendZone, trendPercentile: 0.55,
      valuationZone: basis == "valuation" ? zone : nil, valuationPercentile: basis == "valuation" ? percentile : nil
    )
  }

  static func detail(
    symbol: String,
    forming: CadenceZoneDTO,
    confirmed: CadenceZoneDTO? = nil,
    history: [CadenceHistoryPointDTO],
    valuation: CadenceValuationDTO?
  ) -> CadenceStockDetailDTO {
    let locked = CadenceTimeframeDTO(locked: true, confirmed: nil, forming: nil, history: nil, valuation: nil)
    return CadenceStockDetailDTO(
      symbol: symbol, status: "ready",
      timeframes: [
        "M": CadenceTimeframeDTO(
          locked: false, confirmed: confirmed ?? forming, forming: forming, history: history, valuation: valuation
        ),
        "W": locked, "Q": locked, "Y": locked
      ],
      rules: rules
    )
  }

  /// A 2x stock on valuation, one month after closing in Steady.
  static let twoX = detail(
    symbol: "AMZN",
    forming: reading(.x2, close: 182.4, percentile: 0.18),
    confirmed: reading(.steady, close: 196, percentile: 0.31),
    history: history(endClose: 182.4, endZone: .x2),
    valuation: CadenceValuationDTO(
      asOf: "2026-12-01", disagree: true,
      multiples: [
        CadenceMultipleDTO(metric: "pe", status: "valid", value: 31.2, median: 58.4, percentile: 0.14, quarterEnd: "2026-09-30"),
        CadenceMultipleDTO(metric: "ps", status: "valid", value: 2.9, median: 3.1, percentile: 0.38, quarterEnd: "2026-09-30"),
        CadenceMultipleDTO(metric: "pfcf", status: "undefined", value: nil, median: 41, percentile: 1, quarterEnd: "2026-09-30"),
        CadenceMultipleDTO(metric: "evEbitda", status: "valid", value: 14.8, median: 22.5, percentile: 0.21, quarterEnd: "2026-03-31")
      ],
      priceLevels: CadencePriceLevelsDTO(x4: 141.2, x3: 158.9, x2: 186.3, extended: 251.7, veryExtended: 279.4)
    )
  )

  /// A golden 4x whose revenue check couldn't run.
  static let golden = detail(
    symbol: "NVDA",
    forming: reading(.x4, close: 96.5, percentile: 0.02, guardChecked: false, trendZone: .x2),
    history: history(endClose: 96.5, endZone: .x4),
    valuation: CadenceValuationDTO(
      asOf: "2026-12-01", disagree: false,
      multiples: [
        CadenceMultipleDTO(metric: "pe", status: "valid", value: 19.8, median: 80.1, percentile: 0.02, quarterEnd: "2026-09-30"),
        CadenceMultipleDTO(metric: "ps", status: "valid", value: 9.4, median: 21.3, percentile: 0.04, quarterEnd: "2026-09-30")
      ],
      priceLevels: CadencePriceLevelsDTO(x4: 98.1, x3: 112.6, x2: 131, extended: 214.9, veryExtended: 246.2)
    )
  )

  /// An ETF: no valuation, so the trend leads.
  static let trendOnly = detail(
    symbol: "VWCE",
    forming: reading(.steady, close: 128.4, percentile: 0.62, basis: "trend"),
    history: history(endClose: 128.4, endZone: .steady),
    valuation: nil
  )

  /// Extended: the violet end of the ramp, with no multiplier.
  static let extended = detail(
    symbol: "MSFT",
    forming: reading(.extended, close: 512, percentile: 0.93),
    history: history(endClose: 512, endZone: .extended),
    valuation: CadenceValuationDTO(
      asOf: "2026-12-01", disagree: false,
      multiples: [
        CadenceMultipleDTO(metric: "pe", status: "valid", value: 38.2, median: 30.4, percentile: 0.91, quarterEnd: "2026-09-30"),
        CadenceMultipleDTO(metric: "ps", status: "valid", value: 13.1, median: 10.2, percentile: 0.94, quarterEnd: "2026-09-30")
      ],
      priceLevels: CadencePriceLevelsDTO(x4: nil, x3: 301.5, x2: 352, extended: 488.3, veryExtended: 547.9)
    )
  )

  /// A mixed list: two golden zones, a 2x with a forming note, a fund, an
  /// Extended stock and two symbols waiting for a reading.
  static let list: [CadenceListItemDTO] = [
    CadenceListItemDTO(symbol: "NVDA", status: "ready", confirmed: reading(.x4, close: 96.5, percentile: 0.02),
                       forming: reading(.x4, close: 96.5, percentile: 0.02)),
    CadenceListItemDTO(symbol: "ADBE", status: "ready", confirmed: reading(.x3, close: 352.1, percentile: 0.07),
                       forming: reading(.x3, close: 352.1, percentile: 0.07)),
    CadenceListItemDTO(symbol: "PYPL", status: "ready", confirmed: reading(.x4, close: 58.2, percentile: 0.01),
                       forming: reading(.x3, close: 61.4, percentile: 0.06)),
    CadenceListItemDTO(symbol: "AMZN", status: "ready", confirmed: reading(.steady, close: 196, percentile: 0.31),
                       forming: reading(.x2, close: 182.4, percentile: 0.18)),
    CadenceListItemDTO(symbol: "VWCE", status: "ready", confirmed: reading(.steady, close: 128.4, percentile: 0.62, basis: "trend"),
                       forming: reading(.steady, close: 128.4, percentile: 0.62, basis: "trend")),
    CadenceListItemDTO(symbol: "MSFT", status: "ready", confirmed: reading(.extended, close: 512, percentile: 0.93),
                       forming: reading(.extended, close: 512, percentile: 0.93)),
    CadenceListItemDTO(symbol: "ASML", status: "pending", confirmed: nil, forming: nil),
    CadenceListItemDTO(symbol: "SAP", status: "pending", confirmed: nil, forming: nil)
  ]

  static let notCovered = CadenceStockDetailDTO(symbol: "ASML", status: "pending", timeframes: [:], rules: rules)
}

private struct CadenceStockPreview: View {
  let detail: CadenceStockDetailDTO
  var timeframe = "M"
  var isPro = false

  var body: some View {
    ScrollView {
      CadenceStockTabContent(
        detail: detail, timeframe: .constant(timeframe), currencyCode: "USD", isPro: isPro,
        onShowPaywall: {}
      )
      .padding()
    }
    .background(AppTheme.Colors.pageBackground)
  }
}

#Preview("2x") { CadenceStockPreview(detail: CadenceStockPreviewData.twoX) }
#Preview("4x golden, dark") {
  CadenceStockPreview(detail: CadenceStockPreviewData.golden).preferredColorScheme(.dark)
}
#Preview("Trend only, largest text") {
  CadenceStockPreview(detail: CadenceStockPreviewData.trendOnly).dynamicTypeSize(.accessibility5)
}
#Preview("Extended") { CadenceStockPreview(detail: CadenceStockPreviewData.extended) }
#Preview("Locked week") { CadenceStockPreview(detail: CadenceStockPreviewData.twoX, timeframe: "W") }
#Preview("Zones list") {
  ScrollView {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
      CadenceZonesList(model: CadenceZonesModel(items: CadenceStockPreviewData.list), isHeld: true)
    }
    .padding()
  }
  .background(AppTheme.Colors.pageBackground)
}
#Preview("Not covered") { CadenceStockPreview(detail: CadenceStockPreviewData.notCovered) }
#endif
