import StockPlanShared
import SwiftUI
import XCTest
@testable import financeplan

/// The source line under a module's data: source, date, cadence.
final class SourceFooterTests: XCTestCase {
  private let english = Locale(identifier: "en_US")
  private let portuguese = Locale(identifier: "pt_PT")

  private func meta(
    source: String = "SEC filings (13F)",
    sourceUrl: String? = nil,
    asOf: String = "2026-09-30",
    cadence: DataCadence = .quarterly,
    stale: Bool = false,
    notice: String? = nil
  ) -> DataMeta {
    DataMeta(
      source: source, sourceUrl: sourceUrl, asOf: asOf, updatedAt: "2026-12-30T01:00:00Z",
      cadence: cadence, stale: stale, notice: notice
    )
  }

  private func text(_ meta: DataMeta, _ locale: Locale? = nil) -> String {
    SourceFooter.Model.make(meta, locale: locale ?? english).text
  }

  func testQuarterlyNamesTheQuarterEnd() {
    XCTAssertEqual(text(meta()), "SEC filings (13F) · Quarter to 30 Sep 2026 · Quarterly")
  }

  func testOtherCadencesSayAsOf() {
    XCTAssertEqual(
      text(meta(source: "US Treasury", asOf: "2026-12-28", cadence: .daily)),
      "US Treasury · As of 28 Dec 2026 · Daily"
    )
  }

  func testEveryKnownCadenceHasALabel() {
    let labels: [DataCadence: String] = [
      .intraday: "May be delayed", .daily: "Daily", .twiceMonthly: "Twice a month",
      .monthly: "Monthly", .quarterly: "Quarterly", .fixed: "Fixed"
    ]
    for (cadence, label) in labels {
      XCTAssertTrue(text(meta(cadence: cadence)).hasSuffix(" · \(label)"), label)
    }
  }

  func testUnknownCadenceEndsAfterTheDate() {
    XCTAssertEqual(text(meta(cadence: .unknown)), "SEC filings (13F) · As of 30 Sep 2026")
  }

  func testADateThatIsNotADateIsLeftOut() {
    for asOf in ["", "soon", "2026-02-31"] {
      XCTAssertEqual(text(meta(asOf: asOf)), "SEC filings (13F) · Quarterly", asOf)
    }
  }

  func testOnlyAnHTTPSSourceIsALink() {
    func url(_ raw: String?) -> URL? {
      SourceFooter.Model.make(meta(sourceUrl: raw), locale: english).url
    }
    XCTAssertEqual(url("https://www.sec.gov/")?.absoluteString, "https://www.sec.gov/")
    XCTAssertNil(url("http://www.sec.gov/"))
    XCTAssertNil(url("javascript:alert(1)"))
    XCTAssertNil(url("https:"))
    XCTAssertNil(url(nil))
  }

  func testSpokenLineHasNoSeparatorDots() {
    let model = SourceFooter.Model.make(meta(), locale: english)
    XCTAssertEqual(model.accessibilityLabel, "SEC filings (13F), Quarter to 30 Sep 2026, Quarterly")
  }

  func testAStaleLineSaysItIsOutOfDateAfterTheDate() {
    let model = SourceFooter.Model.make(meta(stale: true), locale: english)
    XCTAssertEqual(texts(model, .warning), ["Quarter to 30 Sep 2026", "Out of date"])
    XCTAssertEqual(model.text, "SEC filings (13F) · Quarter to 30 Sep 2026 · Out of date · Quarterly")
  }

  func testAStaleLineSaysItInPortuguese() {
    XCTAssertEqual(
      text(meta(stale: true), portuguese),
      "SEC filings (13F) · Trimestre até 30 set. 2026 · Desatualizado · Trimestral"
    )
  }

  func testAStaleLineWithoutADateStillSaysIt() {
    XCTAssertEqual(text(meta(asOf: "soon", stale: true)), "SEC filings (13F) · Out of date · Quarterly")
  }

  func testAFreshLineDoesNotSayOutOfDate() {
    let model = SourceFooter.Model.make(meta(), locale: english)
    XCTAssertEqual(texts(model, .warning), [])
    XCTAssertFalse(model.text.contains("Out of date"), model.text)
    XCTAssertFalse(model.accessibilityLabel.contains("Out of date"), model.accessibilityLabel)
  }

  func testAStaleLineIsSpokenAsStale() {
    let model = SourceFooter.Model.make(meta(stale: true), locale: english)
    XCTAssertEqual(model.accessibilityLabel, "SEC filings (13F), Quarter to 30 Sep 2026, Out of date, Quarterly")
  }

  func testTheCivilDateDoesNotMoveWithTheDeviceTimeZone() throws {
    let saved = NSTimeZone.default
    defer { NSTimeZone.default = saved }
    // The furthest behind UTC and the furthest ahead of it.
    for zone in ["Pacific/Honolulu", "Pacific/Kiritimati"] {
      NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
      XCTAssertTrue(text(meta()).contains("30 Sep 2026"), zone)
    }
  }

  func testThePassedLocaleChoosesTheLanguage() {
    let line = text(meta(), portuguese)
    XCTAssertTrue(line.contains("Trimestre até 30"), line)
    XCTAssertTrue(line.hasSuffix(" · Trimestral"), line)
  }

  // MARK: - What the view draws

  private func texts(_ model: SourceFooter.Model, _ role: SourceFooter.Role) -> [String] {
    model.parts.filter { $0.role == role }.map(\.text)
  }

  func testPartsSayWhatIsALinkAndWhatIsAWarning() {
    let linked = SourceFooter.Model.make(meta(sourceUrl: "https://www.sec.gov/", stale: true), locale: english)
    XCTAssertEqual(texts(linked, .link), ["SEC filings (13F)"])
    XCTAssertEqual(texts(linked, .warning), ["Quarter to 30 Sep 2026", "Out of date"])
    XCTAssertEqual(texts(linked, .plain), ["Quarterly"])

    let bare = SourceFooter.Model.make(meta(), locale: english)
    XCTAssertEqual(texts(bare, .plain), ["SEC filings (13F)", "Quarter to 30 Sep 2026", "Quarterly"])
    XCTAssertEqual(bare.parts.count, 3)
  }

  func testTheDrawnLineIsTheTextWithEachPartInItsOwnStyle() {
    let metas = [
      meta(), meta(stale: true), meta(sourceUrl: "https://www.sec.gov/", stale: true),
      meta(sourceUrl: "https://www.sec.gov/", asOf: "soon", cadence: .unknown)
    ]
    for meta in metas {
      let model = SourceFooter.Model.make(meta, locale: english)
      let line = SourceFooter.line(model)
      XCTAssertEqual(String(line.characters), model.text)
      let underlined = line.runs.filter { $0.swiftUI.underlineStyle != nil }.map { String(line[$0.range].characters) }
      let coloured = line.runs.filter { $0.swiftUI.foregroundColor == AppTheme.Colors.warning }
        .map { String(line[$0.range].characters) }
      XCTAssertEqual(underlined, texts(model, .link), model.text)
      XCTAssertEqual(coloured, texts(model, .warning), model.text)
    }
  }

  @MainActor
  private func height(_ meta: DataMeta) -> CGFloat {
    UIHostingController(rootView: SourceFooter(meta).frame(width: 340))
      .sizeThatFits(in: CGSize(width: 340, height: 1000)).height
  }

  /// The tap area is room in the layout, so it cannot reach over a neighbour.
  @MainActor
  func testALinkTakes44PointsAndTheNoticeComesBelowThem() {
    let url = "https://www.sec.gov/"
    let bare = height(meta())
    let notice = height(meta(notice: "Filed late.")) - bare - AppTheme.Spacing.xs
    XCTAssertLessThan(bare, 20)
    XCTAssertEqual(height(meta(sourceUrl: url)), 44, accuracy: 0.5)
    XCTAssertEqual(height(meta(sourceUrl: url, notice: "Filed late.")), 44 + notice, accuracy: 0.5)
  }

  // MARK: - String catalog

  func testSourceLineStringsHavePortugueseTranslations() throws {
    let catalog = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("financeplan/Localizable.xcstrings")
    let json = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
    let strings = try XCTUnwrap(json["strings"] as? [String: Any])
    let expected = [
      "May be delayed": "Pode ter atraso", "Daily": "Diário", "Twice a month": "Duas vezes por mês",
      "Monthly": "Mensal", "Quarterly": "Trimestral", "Fixed": "Fixo",
      "Quarter to %@": "Trimestre até %@", "Out of date": "Desatualizado",
      // Beside "Quarterly" in the chart builder.
      "Annual": "Anual", "Period": "Período"
    ]
    for (key, value) in expected {
      let entry = strings[key] as? [String: Any]
      let localizations = entry?["localizations"] as? [String: Any]
      let unit = (localizations?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      XCTAssertEqual(unit?["value"] as? String, value, key)
    }
  }
}
