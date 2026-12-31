import StockPlanShared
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
    stale: Bool = false
  ) -> DataMeta {
    DataMeta(
      source: source, sourceUrl: sourceUrl, asOf: asOf, updatedAt: "2026-12-30T01:00:00Z",
      cadence: cadence, stale: stale, notice: nil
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
      .intraday: "Intraday", .daily: "Daily", .twiceMonthly: "Twice a month",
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
    XCTAssertTrue(model.isStale)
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
    XCTAssertFalse(model.isStale)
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
    NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Pacific/Honolulu"))
    XCTAssertTrue(text(meta()).contains("30 Sep 2026"))
  }

  func testThePassedLocaleChoosesTheLanguage() {
    let line = text(meta(), portuguese)
    XCTAssertTrue(line.contains("Trimestre até 30"), line)
    XCTAssertTrue(line.hasSuffix(" · Trimestral"), line)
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
      "Intraday": "Durante o dia", "Daily": "Diário", "Twice a month": "Duas vezes por mês",
      "Monthly": "Mensal", "Quarterly": "Trimestral", "Fixed": "Fixo",
      "Quarter to %@": "Trimestre até %@", "Out of date": "Desatualizado"
    ]
    for (key, value) in expected {
      let entry = strings[key] as? [String: Any]
      let localizations = entry?["localizations"] as? [String: Any]
      let unit = (localizations?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      XCTAssertEqual(unit?["value"] as? String, value, key)
    }
  }
}
