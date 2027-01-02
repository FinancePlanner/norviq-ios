import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// The same cases as the web's `dips/model.spec.ts`: both apps say the same things.
final class DipListModelTests: XCTestCase {
  private let en = Locale(identifier: "en_US")
  private let pt = Locale(identifier: "pt_PT")

  // MARK: Builders

  private func distances(_ value: Double?, sma200: Double?? = nil) -> DipDistancesDTO {
    DipDistancesDTO(
      sma200: sma200 ?? value, sma100: value, sma50: value, sma10: value, high52w: value,
      d1: value, w1: value, m1: value, m3: value, m6: value, y1: value
    )
  }

  private func item(
    _ symbol: String,
    _ distance: Double?,
    status: DipStatus = .ready,
    stockId: String? = "id",
    name: String? = nil,
    asOf: String? = "2026-12-18",
    close: Double? = 110,
    currency: String? = "USD",
    sessions: Int = 260,
    distances custom: DipDistancesDTO? = nil,
    trend: [Double] = [113.6, 113.9, 110],
    zone: CadenceZoneKind? = nil
  ) -> DipItemDTO {
    DipItemDTO(
      symbol: symbol, stockId: stockId, name: name, status: status, asOf: asOf, close: close,
      currency: currency, sessions: sessions, distances: custom ?? distances(distance),
      trend: trend, cadenceZone: zone
    )
  }

  private func model(
    _ items: [DipItemDTO], _ reference: DipReference = .sma200, locale: Locale? = nil,
    asOf: String? = "2026-12-18"
  ) -> DipListModel {
    DipListModel(list: DipListDTO(asOf: asOf, items: items), reference: reference, locale: locale ?? en)
  }

  private func symbols(_ rows: [DipListModel.Row]) -> [String] { rows.map(\.symbol) }

  private func usd(_ locale: Locale) -> String {
    MoneyFormatter.string(110, currencyCode: "USD", locale: locale)
  }

  // MARK: Ranking

  func testReferencesInOrder() {
    XCTAssertEqual(
      DipReference.allCases.map(\.rawValue),
      ["sma200", "sma100", "sma50", "sma10", "high52w", "d1", "w1", "m1", "m3", "m6", "y1"]
    )
  }

  func testEachReferenceRanksByItsOwnDistance() {
    let item = item(
      "A", nil,
      distances: DipDistancesDTO(
        sma200: -0.01, sma100: -0.02, sma50: -0.03, sma10: -0.04, high52w: -0.05,
        d1: -0.06, w1: -0.07, m1: -0.08, m3: -0.09, m6: -0.10, y1: -0.11
      )
    )
    XCTAssertEqual(
      DipReference.allCases.map { model([item], $0).below.first?.distance },
      (1...11).map { MoneyFormatter.percentSigned(Double(-$0) / 100, locale: en) }
    )
  }

  func testSortsTheDeepestFallFirst() {
    let m = model([item("A", -0.02), item("B", 0.3), item("C", -0.2), item("D", 0), item("E", 0.1)])
    XCTAssertEqual(symbols(m.below), ["C", "A"])
    XCTAssertEqual(symbols(m.above), ["D", "E", "B"])
  }

  func testBreaksTiesBySymbol() {
    let m = model([
      item("ZZZ", -0.1), item("AAA", -0.1), item("YYY", 0.1), item("BBB", 0.1), item("N2", nil),
      item("N1", nil), item("O2", nil, status: .stale), item("O1", nil, status: .stale)
    ])
    XCTAssertEqual(symbols(m.below), ["AAA", "ZZZ"])
    XCTAssertEqual(symbols(m.above), ["BBB", "YYY"])
    XCTAssertEqual(m.tooFew.map(\.symbol), ["N1", "N2"])
    XCTAssertEqual(m.old.map(\.symbol), ["O1", "O2"])
  }

  func testADistanceThatPrintsAsZeroIsNotBelow() {
    let m = model([item("FLAT", -0.0004), item("DOWN", -0.0006)])
    XCTAssertEqual(symbols(m.below), ["DOWN"])
    XCTAssertEqual(symbols(m.above), ["FLAT"])
    XCTAssertEqual(m.above.first?.isBelow, false)
    XCTAssertEqual(m.summary, "1 of 2 is below its 200-day average")
  }

  func testThePrintedFigureDecidesWhatIsBelow() {
    let m = model([item("HALF", -0.0005), item("LESS", -0.0004)])
    XCTAssertEqual(symbols(m.below), ["HALF"])
    XCTAssertEqual(m.below.map(\.distance), ["\u{2212}0.1%"])
    XCTAssertEqual(symbols(m.above), ["LESS"])
    XCTAssertEqual(m.above.map(\.distance), ["0.0%"])
  }

  func testZeroHasNoMinusSign() {
    for distance in [-0.00049, -0.0004, -0.0000001, -0.0] {
      let english = model([item("A", distance)], .m1).above.first
      XCTAssertEqual(english?.distance, "0.0%", "\(distance)")
      XCTAssertEqual(english?.spoken, "unchanged", "\(distance)")
      let portuguese = model([item("A", distance)], .m1, locale: pt).above.first
      XCTAssertEqual(portuguese?.distance, "0,0%", "\(distance)")
      XCTAssertEqual(portuguese?.spoken, "inalterado", "\(distance)")
    }
  }

  func testSaysWhenNothingCanBeCompared() {
    XCTAssertEqual(model([item("NEW", nil)]).summary, "None of these can be compared yet")
    XCTAssertEqual(
      model([item("OLD", nil, status: .stale)], locale: pt).summary,
      "Ainda não é possível comparar nenhuma destas ações")
    XCTAssertEqual(model([item("WAIT", nil, status: .waiting)]).summary, "")
    XCTAssertEqual(model([]).summary, "")
  }

  /// The server sends up to 42 closes for six months.
  func testAShortHistoryTakesItsShareOfTheLine() throws {
    func share(_ closes: Int) throws -> CGFloat {
      let trend = (0..<closes).map { Double($0) }
      return try XCTUnwrap(model([item("A", -0.1, trend: trend)]).below.first).trendShare
    }
    XCTAssertEqual(try share(42), 1)
    XCTAssertEqual(try share(50), 1)
    XCTAssertEqual(try share(21), 20.0 / 41, accuracy: 0.0001)
    XCTAssertEqual(try share(0), 0)
  }

  // MARK: Rows

  func testWordsARow() throws {
    let m = model([
      item("AAPL", -0.156, stockId: "stock-1", name: "Apple Inc", zone: .x2),
      item("UP", 0.078)
    ])
    let row = try XCTUnwrap(m.below.first)
    XCTAssertEqual(row.id, "AAPL")
    XCTAssertEqual(row.stockID, "stock-1")
    XCTAssertEqual(row.name, "Apple Inc")
    XCTAssertEqual(row.price, usd(en))
    XCTAssertEqual(row.distance, "\u{2212}15.6%")
    XCTAssertEqual(row.spoken, "15.6% below")
    XCTAssertEqual(row.barShare, 1)
    XCTAssertTrue(row.isBelow)
    XCTAssertEqual(row.zone, .x2)
    XCTAssertNil(row.ownDate)
    let up = try XCTUnwrap(m.above.first)
    XCTAssertNil(up.name)
    XCTAssertEqual(up.distance, "+7.8%")
    XCTAssertEqual(up.spoken, "7.8% above")
    XCTAssertEqual(up.barShare, 0.5)
    XCTAssertNil(up.zone)
  }

  func testNoBarWhenEveryDistanceIsZero() {
    XCTAssertEqual(model([item("A", 0)]).above.first?.barShare, 0)
  }

  func testARowWithoutAStockIdIsShownWithNone() {
    let m = model([
      item("A", -0.1, stockId: nil), item("B", nil, stockId: nil), item("C", nil, status: .stale, stockId: "c")
    ])
    XCTAssertEqual(symbols(m.below), ["A"])
    XCTAssertNil(m.below.first?.stockID)
    XCTAssertEqual(m.tooFew.map(\.stockID), [nil])
    XCTAssertEqual(m.old.map(\.stockID), ["c"])
  }

  func testNoChipForAZoneThatIsUnknownOrUnranked() {
    let m = model([
      item("A", -0.3, zone: .unknown), item("B", -0.2, zone: .insufficient), item("C", -0.1, zone: nil),
      item("D", -0.05, zone: .veryExtended)
    ])
    XCTAssertEqual(m.below.map(\.zone), [nil, nil, nil, .veryExtended])
  }

  func testWritesAPlainNumberWithoutACurrency() {
    let items = [
      item("AAA", -0.1, currency: nil), item("BBB", nil, currency: nil),
      item("CCC", nil, status: .stale, currency: nil)
    ]
    for (locale, plain) in [(en, "110.00"), (pt, "110,00")] {
      let m = model(items, locale: locale)
      XCTAssertEqual(
        [m.below.first?.price, m.tooFew.first?.price, m.old.first?.price], [plain, plain, plain]
      )
    }
  }

  func testScalesTheTrendToTheUnitRange() {
    XCTAssertEqual(model([item("A", -0.1, trend: [10, 30, 20])]).below.first?.trend, [0, 1, 0.5])
    XCTAssertEqual(model([item("A", -0.1, trend: [5, 5, 5])]).below.first?.trend, [0.5, 0.5, 0.5])
    XCTAssertEqual(model([item("A", -0.1, trend: [5])]).below.first?.trend, [])
    XCTAssertEqual(model([item("A", -0.1, trend: [])]).below.first?.trend, [])
  }

  // MARK: Days

  func testShowsTheDayOfARowWhoseLastDayIsNotTheLists() {
    let m = model([item("AAA", -0.1), item("BBB", -0.05, asOf: "2026-12-17")])
    XCTAssertEqual(m.asOf, "18 Dec 2026")
    XCTAssertEqual(m.below.map(\.ownDate), [nil, "17 Dec 2026"])
  }

  func testACalendarDayDoesNotShiftWithTheTimeZone() throws {
    let original = NSTimeZone.default
    defer { NSTimeZone.default = original }
    for zone in ["Pacific/Pago_Pago", "America/Los_Angeles", "Pacific/Kiritimati"] {
      NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
      let m = model([item("A", -0.1, asOf: "2026-12-17")])
      XCTAssertEqual(m.asOf, "18 Dec 2026", zone)
      XCTAssertEqual(m.below.first?.ownDate, "17 Dec 2026", zone)
    }
  }

  func testHasNoDateWhenTheServerSendsNone() {
    let m = model([item("A", nil, status: .waiting, asOf: nil)], asOf: nil)
    XCTAssertNil(m.asOf)
    XCTAssertEqual(m.summary, "")
    XCTAssertEqual(m.waiting, ["A"])
  }

  // MARK: Stocks listed apart

  func testListsAStockWithoutTheChosenFigureApartNotAsZero() {
    let items = [
      item("GAP", nil, sessions: 64, distances: distances(-0.2, sma200: .some(nil))), item("AAA", 0.1)
    ]
    let m = model(items)
    XCTAssertEqual(
      m.tooFew, [DipListModel.Aside(symbol: "GAP", stockID: "id", price: usd(en), note: "64 trading days")]
    )
    XCTAssertEqual(symbols(m.below) + symbols(m.above), ["AAA"])
    XCTAssertEqual(symbols(model(items, .sma50).below), ["GAP"])
  }

  func testCountsTradingDays() {
    let items = [item("A", nil, sessions: 1), item("B", nil, sessions: 64)]
    XCTAssertEqual(model(items).tooFew.map(\.note), ["1 trading day", "64 trading days"])
    XCTAssertEqual(
      model(items, locale: pt).tooFew.map(\.note), ["1 dia de negociação", "64 dias de negociação"]
    )
  }

  func testListsAnOldPriceApartWithItsDate() {
    let m = model([item("SHEL", nil, status: .stale, asOf: "2026-12-09", trend: [])])
    XCTAssertEqual(
      m.old, [DipListModel.Aside(symbol: "SHEL", stockID: "id", price: usd(en), note: "Close of 9 Dec 2026")]
    )
    XCTAssertEqual(m.summary, "None of these can be compared yet")
  }

  func testAnOldPriceIsNeverRankedEvenWithAFigure() {
    let m = model([item("OLD", -0.5, status: .stale, asOf: "2026-12-09"), item("AAA", -0.1), item("BBB", 0.1)])
    XCTAssertEqual(m.old.map(\.symbol), ["OLD"])
    XCTAssertEqual(symbols(m.below), ["AAA"])
    XCTAssertEqual(symbols(m.above), ["BBB"])
    XCTAssertEqual(m.summary, "1 of 2 is below its 200-day average")
    XCTAssertEqual(m.below.first?.barShare, 1, "An old price must not set the scale")
  }

  func testAnUnknownStatusOrAMissingCloseIsWaiting() {
    let m = model([
      item("ODD", -0.1, status: .unknown), item("NEXT", -0.1, status: .waiting),
      item("NOCLOSE", -0.1, close: nil), item("OLDNOCLOSE", -0.1, status: .stale, close: nil)
    ])
    XCTAssertEqual(m.waiting, ["NEXT", "NOCLOSE", "ODD", "OLDNOCLOSE"])
    XCTAssertTrue(m.below.isEmpty && m.above.isEmpty && m.tooFew.isEmpty && m.old.isEmpty)
    XCTAssertFalse(m.isEmpty)
  }

  func testIsEmptyOnlyForAnAnswerWithoutStocks() {
    let m = model([], asOf: nil)
    XCTAssertTrue(m.isEmpty)
    XCTAssertNil(m.asOf)
    XCTAssertEqual(m.summary, "")
  }

  // MARK: Sentences

  func testSaysTheDistanceInWords() {
    let average = (["10.0% below", "level", "4.0% above"], ["10,0% abaixo", "ao mesmo nível", "4,0% acima"])
    let change = (["down 10.0%", "unchanged", "up 4.0%"], ["desceu 10,0%", "inalterado", "subiu 4,0%"])
    let items = [item("A", -0.1), item("B", 0.0004), item("C", 0.04)]
    for reference in DipReference.allCases {
      let isChange = [.d1, .w1, .m1, .m3, .m6, .y1].contains(reference)
      let (english, portuguese) = isChange ? change : average
      for (locale, expected) in [(en, english), (pt, portuguese)] {
        let m = model(items, reference, locale: locale)
        XCTAssertEqual((m.below + m.above).map(\.spoken), expected, "\(reference)")
      }
    }
  }

  func testTitlesTheTwoGroups() {
    for reference in DipReference.allCases {
      let isChange = [.d1, .w1, .m1, .m3, .m6, .y1].contains(reference)
      let english = model([], reference)
      XCTAssertEqual(
        [english.belowTitle, english.aboveTitle],
        isChange ? ["Fell", "Unchanged or up"] : ["Below", "At or above"], "\(reference)"
      )
      let portuguese = model([], reference, locale: pt)
      XCTAssertEqual(
        [portuguese.belowTitle, portuguese.aboveTitle],
        isChange ? ["Desceram", "Sem alteração ou a subir"] : ["Abaixo", "Ao nível ou acima"], "\(reference)"
      )
    }
  }

  /// One below and two below, of three, in both languages.
  private static let summaries: [DipReference: [String]] = [
    .sma200: [
      "1 of 3 is below its 200-day average", "2 of 3 are below their 200-day average",
      "1 de 3 está abaixo da média de 200 dias", "2 de 3 estão abaixo da média de 200 dias"
    ],
    .sma100: [
      "1 of 3 is below its 100-day average", "2 of 3 are below their 100-day average",
      "1 de 3 está abaixo da média de 100 dias", "2 de 3 estão abaixo da média de 100 dias"
    ],
    .sma50: [
      "1 of 3 is below its 50-day average", "2 of 3 are below their 50-day average",
      "1 de 3 está abaixo da média de 50 dias", "2 de 3 estão abaixo da média de 50 dias"
    ],
    .sma10: [
      "1 of 3 is below its 10-day average", "2 of 3 are below their 10-day average",
      "1 de 3 está abaixo da média de 10 dias", "2 de 3 estão abaixo da média de 10 dias"
    ],
    .high52w: [
      "1 of 3 is below its 52-week high", "2 of 3 are below their 52-week high",
      "1 de 3 está abaixo do máximo de 52 semanas", "2 de 3 estão abaixo do máximo de 52 semanas"
    ],
    .d1: [
      "1 of 3 fell over 1 day", "2 of 3 fell over 1 day",
      "1 de 3 desceu em 1 dia", "2 de 3 desceram em 1 dia"
    ],
    .w1: [
      "1 of 3 fell over 1 week", "2 of 3 fell over 1 week",
      "1 de 3 desceu em 1 semana", "2 de 3 desceram em 1 semana"
    ],
    .m1: [
      "1 of 3 fell over 1 month", "2 of 3 fell over 1 month",
      "1 de 3 desceu em 1 mês", "2 de 3 desceram em 1 mês"
    ],
    .m3: [
      "1 of 3 fell over 3 months", "2 of 3 fell over 3 months",
      "1 de 3 desceu em 3 meses", "2 de 3 desceram em 3 meses"
    ],
    .m6: [
      "1 of 3 fell over 6 months", "2 of 3 fell over 6 months",
      "1 de 3 desceu em 6 meses", "2 de 3 desceram em 6 meses"
    ],
    .y1: [
      "1 of 3 fell over 1 year", "2 of 3 fell over 1 year",
      "1 de 3 desceu em 1 ano", "2 de 3 desceram em 1 ano"
    ]
  ]

  func testWordsTheCountForEveryReference() {
    for reference in DipReference.allCases {
      let said = [en, pt].flatMap { locale in
        [0.1, -0.1].map { second in
          model([item("A", -0.1), item("B", second), item("C", 0.1)], reference, locale: locale).summary
        }
      }
      XCTAssertEqual(said, Self.summaries[reference], "\(reference)")
    }
  }

  func testWordsTheCountWhenNoneIsBelow() {
    let items = [item("A", 0), item("B", 0.1), item("C", 0.2)]
    XCTAssertEqual(model(items).summary, "0 of 3 are below their 200-day average")
    XCTAssertEqual(model(items, locale: pt).summary, "0 de 3 estão abaixo da média de 200 dias")
  }

  func testWritesTheDayInPortuguese() throws {
    let m = model([item("A", -0.1, asOf: "2026-12-17")], locale: pt)
    let calendar = Calendar(identifier: .gregorian)
    let day = { (number: Int) throws -> String in
      let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: number)))
      return AsOf.label(date, locale: self.pt, calendar: calendar)
    }
    XCTAssertEqual(m.asOf, try day(18))
    XCTAssertEqual(m.below.first?.ownDate, try day(17))
    XCTAssertTrue(m.asOf?.contains("dez") == true, m.asOf ?? "nil")
  }
}
