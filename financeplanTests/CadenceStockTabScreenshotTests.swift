import StockPlanShared
import SwiftUI
import XCTest
@testable import financeplan

/// Renders the Cadence tab states to PNG for review, light and dark. Runs
/// only when `CADENCE_SCREENSHOT_DIR` is set (pass it to xcodebuild as
/// `TEST_RUNNER_CADENCE_SCREENSHOT_DIR`). Synthetic prices only.
@MainActor
final class CadenceStockTabScreenshotTests: XCTestCase {
  private func reading(
    _ zone: CadenceZoneKind, close: Double, percentile: Double?, shortHistory: Bool?, months: Int?
  ) -> CadenceZoneDTO {
    CadenceZoneDTO(
      zone: zone, cappedZone: zone, multiplier: 3, guardReason: nil, guardChecked: true,
      periodEnd: "2026-12-31", asOf: "2026-12-18", close: close, trend: nil, distance: nil, percentile: percentile,
      sampleCount: 40, touchZone: nil, ruleVersion: 3, basis: "trend", trendZone: zone, trendPercentile: percentile,
      valuationZone: nil, valuationPercentile: nil, shortHistory: shortHistory, historyMonths: months
    )
  }

  private func history(months: Int) -> [CadenceHistoryPointDTO] {
    (0..<months).map { i in
      let year = 2022 + (i + 6) / 12
      let month = (i + 6) % 12 + 1
      let wave = sin(Double(i) / 6)
      let zone: CadenceZoneKind = wave < -0.8 ? .x3 : wave < -0.5 ? .x2 : wave > 0.85 ? .extended : .steady
      return CadenceHistoryPointDTO(
        periodEnd: String(format: "%04d-%02d-28", year, month), close: 40 * (1 + Double(i) / 60) * (1 + 0.2 * wave),
        trend: nil, zone: zone, touchZone: nil, basis: "trend"
      )
    }
  }

  private func detail(symbol: String, status: String = "ready", forming: CadenceZoneDTO?, months: Int) -> CadenceStockDetailDTO {
    let locked = CadenceTimeframeDTO(locked: true, confirmed: nil, forming: nil, history: nil, valuation: nil)
    return CadenceStockDetailDTO(
      symbol: symbol, status: status,
      timeframes: status == "pending" ? [:] : [
        "M": CadenceTimeframeDTO(
          locked: false, confirmed: nil, forming: forming, history: history(months: months), valuation: nil,
          priceLevels: CadencePriceLevelsDTO(x4: nil, x3: 39.5, x2: 47.2, extended: 66.8, veryExtended: nil)
        ),
        "W": locked, "Q": locked, "Y": locked
      ],
      rules: CadenceRulesDTO(version: 3, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "trend")
    )
  }

  private func write(_ view: some View, name: String, dir: String) throws {
    for scheme in [ColorScheme.light, .dark] {
      let content = view
        .padding()
        .frame(width: 390)
        .background(AppTheme.Colors.pageBackground)
        .environment(\.colorScheme, scheme)
        .dynamicTypeSize(.large)
      let renderer = ImageRenderer(content: content)
      renderer.scale = 3
      let image = try XCTUnwrap(renderer.uiImage)
      let suffix = scheme == .dark ? "dark" : "light"
      try image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(suffix).png"))
    }
  }

  private func tab(_ detail: CadenceStockDetailDTO, isHeld: Bool = false) -> some View {
    CadenceStockTabContent(
      detail: detail, timeframe: .constant("M"), currencyCode: "USD", isHeld: isHeld, isPro: false,
      onShowPaywall: {}
    )
  }

  func testRenderTabStates() throws {
    guard let dir = ProcessInfo.processInfo.environment["CADENCE_SCREENSHOT_DIR"] else {
      throw XCTSkip("Set CADENCE_SCREENSHOT_DIR to render the screenshots")
    }
    let short = reading(.x3, close: 40.2, percentile: 0.22, shortHistory: true, months: 54)
    try write(tab(detail(symbol: "SAMPLE", forming: short, months: 54)), name: "short-history", dir: dir)

    let extended = reading(.extended, close: 70, percentile: 0.93, shortHistory: nil, months: 54)
    try write(tab(detail(symbol: "SAMPLE", forming: extended, months: 54)), name: "extended", dir: dir)

    let underFloor = reading(.insufficient, close: 40.2, percentile: nil, shortHistory: nil, months: 18)
    try write(tab(detail(symbol: "RKLB", forming: underFloor, months: 18)), name: "under-floor", dir: dir)

    try write(
      tab(detail(symbol: "RKLB", status: "pending", forming: nil, months: 0), isHeld: true),
      name: "not-covered", dir: dir
    )
  }
}
