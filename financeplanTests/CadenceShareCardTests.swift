import StockPlanShared
import SwiftUI
import XCTest
@testable import financeplan

/// Synthetic prices only; no real stock's history.
final class CadenceShareCardModelTests: XCTestCase {
  private let enUS = Locale(identifier: "en_US")

  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }

  private func reading(
    _ zone: CadenceZoneKind = .x2,
    close: Double = 60,
    basis: String = "trend",
    shortHistory: Bool? = nil
  ) -> CadenceZoneDTO {
    CadenceZoneDTO(
      zone: zone, cappedZone: zone, multiplier: 2, guardReason: nil, guardChecked: true,
      periodEnd: "2026-12-31", asOf: "2026-12-18", close: close, trend: 70, distance: -0.1, percentile: 0.2,
      sampleCount: 120, touchZone: nil, ruleVersion: 3, basis: basis, trendZone: zone, trendPercentile: 0.2,
      valuationZone: nil, valuationPercentile: nil, shortHistory: shortHistory, historyMonths: 54
    )
  }

  private func detail(
    forming: CadenceZoneDTO?,
    priceLevels: CadencePriceLevelsDTO? = nil,
    valuation: CadenceValuationDTO? = nil,
    status: String = "ready"
  ) -> CadenceStockDetailDTO {
    let history = [
      CadenceHistoryPointDTO(periodEnd: "2026-10-31", close: 72, trend: nil, zone: .steady, touchZone: nil, basis: "trend"),
      CadenceHistoryPointDTO(periodEnd: "2026-11-30", close: 64, trend: nil, zone: .x2, touchZone: nil, basis: "trend")
    ]
    return CadenceStockDetailDTO(
      symbol: "rklb", status: status,
      timeframes: [
        "M": CadenceTimeframeDTO(
          locked: false, confirmed: nil, forming: forming, history: history, valuation: valuation,
          priceLevels: priceLevels
        )
      ],
      rules: CadenceRulesDTO(version: 3, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "trend")
    )
  }

  private func model(_ detail: CadenceStockDetailDTO) -> CadenceShareCardModel? {
    CadenceShareCardModel(detail: detail, currencyCode: "USD", locale: enUS, calendar: calendar)
  }

  func testTitleNamesTheSymbolTimeframeAndDay() throws {
    let m = try XCTUnwrap(model(detail(forming: reading())))
    XCTAssertEqual(m.title, "RKLB · Monthly · 18 Dec 2026")
    XCTAssertEqual(m.closeLine, "Last close $60.00")
    XCTAssertEqual(m.kind, .x2)
    XCTAssertEqual(m.chartPoints.count, 2)
  }

  func testFooterSaysWhatCadenceDoesAndIsNotAdvice() {
    XCTAssertEqual(
      CadenceShareCardModel.footer,
      "Cadence ranks price against the stock's own history. Not financial advice."
    )
  }

  func testShortHistoryIsCarried() throws {
    XCTAssertEqual(try XCTUnwrap(model(detail(forming: reading(.x3, shortHistory: true)))).isShortHistory, true)
    XCTAssertEqual(try XCTUnwrap(model(detail(forming: reading()))).isShortHistory, false)
  }

  func testNothingToShareWithoutARealZone() {
    XCTAssertNil(model(detail(forming: nil)))
    XCTAssertNil(model(detail(forming: reading(.insufficient))))
    XCTAssertNil(model(detail(forming: reading(.unknown))))
    XCTAssertNil(model(detail(forming: reading(), status: "pending")))
  }

  func testUpToThreeLevelsNearestTheCloseHighestFirst() throws {
    let levels = CadencePriceLevelsDTO(x4: nil, x3: 48.2, x2: 55.1, extended: 81.4, veryExtended: nil)
    let m = try XCTUnwrap(model(detail(forming: reading(close: 60), priceLevels: levels)))
    XCTAssertEqual(m.levels.map(\.text), ["Extended above $81.40", "2x below $55.10", "3x below $48.20"])

    let all = CadencePriceLevelsDTO(x4: 30, x3: 48.2, x2: 55.1, extended: 81.4, veryExtended: 95)
    let nearest = try XCTUnwrap(model(detail(forming: reading(close: 60), priceLevels: all)))
    XCTAssertEqual(nearest.levels.map(\.level.kind), [.extended, .x2, .x3])
  }

  func testOlderServerFallsBackToValuationLevelsOnlyOnAValuationBasis() throws {
    let valuation = CadenceValuationDTO(
      asOf: "2026-12-01", disagree: false, multiples: [],
      priceLevels: CadencePriceLevelsDTO(x4: nil, x3: nil, x2: 55.1, extended: nil, veryExtended: nil)
    )
    let onValuation = try XCTUnwrap(model(detail(forming: reading(basis: "valuation"), valuation: valuation)))
    XCTAssertEqual(onValuation.levels.map(\.text), ["2x below $55.10"])
    let onTrend = try XCTUnwrap(model(detail(forming: reading(basis: "trend"), valuation: valuation)))
    XCTAssertTrue(onTrend.levels.isEmpty)
  }

  func testDayTextIsDayFirstInPortugueseToo() throws {
    let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18)))
    XCTAssertEqual(CadenceShareCardModel.dayText(date, locale: enUS, calendar: calendar), "18 Dec 2026")
    XCTAssertTrue(
      CadenceShareCardModel.dayText(date, locale: Locale(identifier: "pt_PT"), calendar: calendar).hasPrefix("18 dez")
    )
  }
}

@MainActor
final class CadenceShareCardRenderTests: XCTestCase {
  private func brightness(_ image: UIImage) throws -> CGFloat {
    let cg = try XCTUnwrap(image.cgImage)
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(cg, in: CGRect(x: -2, y: -(CGFloat(cg.height) - 3), width: CGFloat(cg.width), height: CGFloat(cg.height)))
    let pixel = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
    return (CGFloat(pixel[0]) + CGFloat(pixel[1]) + CGFloat(pixel[2])) / (3 * 255)
  }

  /// A synthetic five-year monthly wave; the card under test, not a price.
  private func sampleModel(shortHistory: Bool) throws -> CadenceShareCardModel {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    let history = (0..<54).map { i -> CadenceHistoryPointDTO in
      let year = 2022 + (i + 6) / 12
      let month = (i + 6) % 12 + 1
      let wave = sin(Double(i) / 6)
      let zone: CadenceZoneKind = wave < -0.8 ? .x3 : wave < -0.5 ? .x2 : wave > 0.85 ? .extended : .steady
      return CadenceHistoryPointDTO(
        periodEnd: String(format: "%04d-%02d-28", year, month), close: 40 * (1 + Double(i) / 60) * (1 + 0.2 * wave),
        trend: nil, zone: zone, touchZone: nil, basis: "trend"
      )
    }
    let close = history.last?.close ?? 60
    let reading = CadenceZoneDTO(
      zone: .x2, cappedZone: .x2, multiplier: 2, guardReason: nil, guardChecked: true,
      periodEnd: "2026-12-31", asOf: "2026-12-18", close: close, trend: nil, distance: nil, percentile: 0.2,
      sampleCount: 40, touchZone: nil, ruleVersion: 3, basis: "trend", trendZone: .x2, trendPercentile: 0.2,
      valuationZone: nil, valuationPercentile: nil, shortHistory: shortHistory, historyMonths: 54
    )
    let detail = CadenceStockDetailDTO(
      symbol: "SAMPLE", status: "ready",
      timeframes: [
        "M": CadenceTimeframeDTO(
          locked: false, confirmed: nil, forming: reading, history: history, valuation: nil,
          priceLevels: CadencePriceLevelsDTO(
            x4: nil, x3: close * 0.84, x2: close * 1.04, extended: close * 1.4, veryExtended: nil
          )
        )
      ],
      rules: CadenceRulesDTO(version: 3, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "trend")
    )
    return try XCTUnwrap(
      CadenceShareCardModel(detail: detail, currencyCode: "USD", locale: Locale(identifier: "en_US"), calendar: calendar)
    )
  }

  /// Always dark, matching the web Cadence card, whatever the phone says.
  func testRendersDarkAt1080By1350EvenWhenThePhoneIsLight() throws {
    let model = try sampleModel(shortHistory: true)
    let card = CadenceShareCard(model: model, currencyCode: "USD").environment(\.colorScheme, .light)
    let fromLightPhone = try XCTUnwrap(
      ChartExporter.exportToImage(card, size: CadenceShareCard.size, scale: CadenceShareCard.scale)
    )
    XCTAssertLessThan(try brightness(fromLightPhone), 0.3, "card followed the phone's light scheme")

    let image = try XCTUnwrap(CadenceShareCard.render(model: model, currencyCode: "USD"))
    XCTAssertEqual(image.size.width * image.scale, 1080, accuracy: 1)
    XCTAssertEqual(image.size.height * image.scale, 1350, accuracy: 1)
    XCTAssertLessThan(try brightness(image), 0.3, "card rendered light")
    // Optional artifact for eyeballing; the simulator shares the host filesystem.
    if let dir = ProcessInfo.processInfo.environment["CADENCE_SHARE_PREVIEW_DIR"] {
      try image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("share-card-dark.png"))
    }
  }

  /// The share item carries only the model; the PNG is made when asked for.
  func testShareItemRendersAPNGOnDemand() async throws {
    let item = CadenceShareItem(model: try sampleModel(shortHistory: false), currencyCode: "USD")
    XCTAssertEqual(item.fileName, "norviq-cadence-SAMPLE.png")
    let data = try await item.pngData()
    XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    let image = try XCTUnwrap(UIImage(data: data))
    XCTAssertEqual(image.size.width * image.scale, 1080, accuracy: 1)
  }
}
