import Foundation
import RevenueCat
import StockPlanShared
import XCTest
@testable import financeplan

/// The filing pack sheet's state machine: the preview JSON becomes `.loaded`,
/// each HTTP status the backend uses for "not yet" maps to its own state, and
/// generate queues a report without touching the preview.
@MainActor
final class TaxFilingPackViewModelTests: XCTestCase {
  func testLoad_DecodesPreviewJSONIntoLoadedState() async throws {
    let service = FilingPackServiceMock()
    service.previewResult = try .success(Self.decodePreview())
    let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)

    await model.load()

    guard case let .loaded(preview) = model.state else {
      return XCTFail("expected .loaded, got \(model.state)")
    }
    XCTAssertEqual(preview.disposalCount, 1)
    XCTAssertEqual(preview.dividendCount, 1)
    XCTAssertEqual(preview.unsupportedCount, 0)
    XCTAssertEqual(preview.jurisdiction, .portugal)
    XCTAssertEqual(preview.rulePackVersion, "PT-2026.2")
    XCTAssertEqual(preview.summary["totalGain"], Decimal(string: "453.64"))
    XCTAssertEqual(preview.sections.first?.id, "anexo-j-9.2A")
    XCTAssertEqual(
      preview.sections.first?.rows.first,
      ["G01", "840", "2025", "09", "1362.73", "2025", "02", "909.09", "0.91"]
    )
    XCTAssertEqual(service.previewTaxYears, [2025])
  }

  func testLoad_MapsHTTPStatusesToStates() async {
    let cases: [(status: Int, expected: TaxFilingPackViewModel.State)] = [
      (402, .paywalled),
      (403, .paywalled),
      (409, .profileIncomplete),
      (422, .unsupported("The filing pack is not available for your jurisdiction yet.")),
      (500, .failed("The server returned 500.")),
    ]
    for testCase in cases {
      let service = FilingPackServiceMock()
      service.previewResult = .failure(TaxServiceError.http(statusCode: testCase.status, message: nil))
      let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)

      await model.load()

      XCTAssertEqual(model.state, testCase.expected, "status \(testCase.status)")
    }
  }

  func testLoad_NonHTTPErrorBecomesFailed() async {
    let service = FilingPackServiceMock()
    service.previewResult = .failure(URLError(.notConnectedToInternet))
    let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)

    await model.load()

    guard case .failed = model.state else {
      return XCTFail("expected .failed, got \(model.state)")
    }
  }

  func testGenerate_QueuesAnnualFilingPackForTheSelectedYear() async throws {
    let service = FilingPackServiceMock()
    service.previewResult = try .success(Self.decodePreview())
    service.createReportResult = .success(
      TaxReportResponse(
        id: "r1",
        taxYear: 2025,
        kind: .annualFilingPack,
        format: .pdf,
        status: "pending",
        createdAt: "2026-09-03T08:00:00.000Z"
      )
    )
    let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)
    await model.load()

    await model.generate(format: .pdf)

    XCTAssertEqual(
      service.createReportRequests,
      [TaxReportRequest(taxYear: 2025, kind: .annualFilingPack, format: .pdf)]
    )
    XCTAssertEqual(model.queuedReport?.id, "r1")
    XCTAssertFalse(model.isGenerating)
    XCTAssertNil(model.generateError)
    guard case .loaded = model.state else {
      return XCTFail("generate must not disturb the loaded preview")
    }
  }

  func testGenerate_FailureSurfacesErrorAndKeepsPreview() async throws {
    let service = FilingPackServiceMock()
    service.previewResult = try .success(Self.decodePreview())
    service.createReportResult = .failure(TaxServiceError.http(statusCode: 429, message: "limit"))
    let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)
    await model.load()

    await model.generate(format: .csv)

    XCTAssertNil(model.queuedReport)
    XCTAssertNotNil(model.generateError)
    XCTAssertFalse(model.isGenerating)
    guard case .loaded = model.state else {
      return XCTFail("a failed generate must keep the preview on screen")
    }
  }

  func testLoad_ClearsQueuedReportWhenYearChanges() async throws {
    let service = FilingPackServiceMock()
    service.previewResult = try .success(Self.decodePreview())
    service.createReportResult = .success(
      TaxReportResponse(
        id: "r1",
        taxYear: 2025,
        kind: .annualFilingPack,
        format: .csv,
        status: "pending",
        createdAt: "2026-09-03T08:00:00.000Z"
      )
    )
    let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)
    await model.load()
    await model.generate(format: .csv)
    XCTAssertNotNil(model.queuedReport)

    model.taxYear = 2024
    await model.load()

    XCTAssertNil(model.queuedReport)
    XCTAssertEqual(service.previewTaxYears, [2025, 2024])
  }

  // MARK: - A pack that was paid for

  private let billing = TaxPackBillingFake()
  private static let locked = Result<FilingPackPreviewResponse, Error>.failure(TaxServiceError.http(statusCode: 403, message: nil))
  private static let broken = Result<FilingPackPreviewResponse, Error>.failure(TaxServiceError.http(statusCode: 500, message: nil))
  private static let offline = Result<FilingPackPreviewResponse, Error>.failure(URLError(.notConnectedToInternet))

  /// The answers come one after the other, and the last one again and again.
  private func makeSheet(
    _ answers: [Result<FilingPackPreviewResponse, Error>], polls: Int = 3, pollDelay: Duration = .zero
  ) -> (TaxFilingPackViewModel, FilingPackServiceMock) {
    let service = FilingPackServiceMock()
    service.previewQueue = Array(answers.dropLast())
    service.previewResult = answers.last ?? Self.locked
    let model = TaxFilingPackViewModel(
      service: service, billing: billing, taxYear: 2025, polls: polls, pollDelay: pollDelay
    )
    return (model, service)
  }

  func testBuy_AsksUntilThePreviewOpens() async throws {
    let (model, service) = try makeSheet([Self.locked, Self.locked, Self.locked, .success(Self.decodePreview())], polls: 5)
    await model.open()
    XCTAssertEqual(model.state, .paywalled)
    XCTAssertFalse(model.isAwaitingPack)
    XCTAssertNotNil(model.package)

    await model.buy()

    guard case .loaded = model.state else { return XCTFail("expected .loaded, got \(model.state)") }
    XCTAssertEqual(service.previewTaxYears.count, 4)
    XCTAssertFalse(model.isAwaitingPack)
    XCTAssertFalse(model.isBuying)
    XCTAssertEqual(billing.paidYears, [], "a pack that is refunded later is for sale again")
  }

  func testBuy_AfterTheLastPollThePackIsNotOfferedAgain() async {
    let (model, service) = makeSheet([Self.locked])
    await model.open()
    await model.buy()

    XCTAssertEqual(model.state, .paywalled)
    XCTAssertEqual(service.previewTaxYears.count, 1 + 3)
    XCTAssertTrue(model.isAwaitingPack)

    // Closed and opened again.
    let (reopened, _) = makeSheet([Self.locked])
    await reopened.open()
    XCTAssertTrue(reopened.isAwaitingPack)
    XCTAssertNil(reopened.package)
    await reopened.buy()
    XCTAssertEqual(billing.purchases, 1)
  }

  func testBuy_ASecondTapDoesNotBuyAgain() async {
    let (model, _) = makeSheet([Self.locked])
    await model.open()
    billing.holdsPurchase = true
    let first = Task { await model.buy() }
    while billing.purchases == 0 { await Task.yield() }

    let second = Task { await model.buy() }
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(billing.purchases, 1)
    billing.holdsPurchase = false
    await first.value
    await second.value
  }

  func testBuy_WithoutAPaymentThePackIsStillOffered() async {
    let (model, service) = makeSheet([Self.locked])
    billing.isCharged = false
    await model.open()
    await model.buy()

    XCTAssertEqual(service.previewTaxYears.count, 1)
    XCTAssertFalse(model.isAwaitingPack)
    XCTAssertNotNil(model.package)
  }

  /// The connection that failed after the payment can fail here too. Each round asks the store again,
  /// so that the payment is sent when the connection is back.
  func testAwaitedPack_GoesOnWithoutAnAnswer() async throws {
    billing.paidYears = [2025]
    let (model, _) = try makeSheet([Self.offline, Self.broken, .success(Self.decodePreview())])
    await model.open()

    guard case .loaded = model.state else { return XCTFail("expected .loaded, got \(model.state)") }
    XCTAssertEqual(billing.asked, [2025, 2025, 2025])
  }

  func testAwaitedPack_ShowsTheServersErrorWhenNothingAsksAnyMore() async throws {
    billing.paidYears = [2025]
    for (last, error) in [(Self.broken, "The server returned 500."), (Self.offline, nil), (Self.locked, nil)] {
      let (model, _) = makeSheet([Self.broken, last], polls: 2)
      // Billing is asked between two rounds, right after the first error.
      var errorsWhilePolling: [String] = []
      billing.onAsked = { if let error = model.awaitedPackError { errorsWhilePolling.append(error) } }
      await model.open()

      XCTAssertTrue(model.isAwaitingPack)
      XCTAssertEqual(model.awaitedPackError, error)
      XCTAssertEqual(errorsWhilePolling, [])
    }
  }

  func testResume_AsksAgainForAnAwaitedPack() async throws {
    billing.paidYears = [2025]
    let (model, service) = try makeSheet([Self.broken, .success(Self.decodePreview())], polls: 1)
    await model.open()
    XCTAssertTrue(model.isAwaitingPack)

    await model.resume()
    guard case .loaded = model.state else { return XCTFail("expected .loaded, got \(model.state)") }
    XCTAssertEqual(billing.asked.count, 2)
    XCTAssertNil(model.awaitedPackError)

    // Nothing is awaited any more.
    await model.resume()
    XCTAssertEqual(service.previewTaxYears.count, 2)
    XCTAssertEqual(billing.asked.count, 2)
  }

  func testResume_StartsNoSecondPolling() async {
    billing.paidYears = [2025]
    let (model, service) = makeSheet([Self.locked], polls: 2, pollDelay: .milliseconds(100))
    let polling = Task { await model.open() }
    while model.state != .paywalled { await Task.yield() }

    await model.resume()
    await polling.value
    XCTAssertEqual(service.previewTaxYears.count, 2)
  }

  /// The year was changed and changed back while the first polling was waiting.
  func testAwaitedPack_AnOlderPollingLeavesALoadedPackAlone() async throws {
    billing.paidYears = [2025]
    let (model, service) = try makeSheet(
      [Self.locked, .success(Self.decodePreview()), Self.locked], polls: 3, pollDelay: .milliseconds(100)
    )
    let older = Task { await model.open() }
    while model.state != .paywalled { await Task.yield() }

    await model.open()
    await older.value
    guard case .loaded = model.state else { return XCTFail("expected .loaded, got \(model.state)") }
    XCTAssertEqual(service.previewTaxYears.count, 2)
  }

  func testAwaitedPack_IsOnlyForTheYearThatWasPaidFor() async {
    let (model, service) = makeSheet([Self.locked])
    await model.open()
    // The payment for 2025 is slow, and the picker shows 2024 by now.
    billing.holdsPurchase = true
    let purchase = Task { await model.buy() }
    while billing.purchases == 0 { await Task.yield() }
    model.taxYear = 2024
    await model.open()
    billing.holdsPurchase = false
    await purchase.value

    XCTAssertEqual(service.previewTaxYears, [2025, 2024])
    XCTAssertFalse(model.isAwaitingPack)

    model.taxYear = 2025
    await model.open()
    XCTAssertTrue(model.isAwaitingPack)
  }

  func testOpen_DropsTheOtherYearAtOnce() async throws {
    let (model, _) = try makeSheet([Self.locked, .success(Self.decodePreview())])
    await model.open()
    XCTAssertNotNil(model.package)
    await model.load()
    guard case .loaded = model.state else { return XCTFail("expected .loaded, got \(model.state)") }

    model.taxYear = 2024
    var whenAsked: (state: TaxFilingPackViewModel.State, hasPackage: Bool)?
    billing.onAsked = { whenAsked = whenAsked ?? (model.state, model.package != nil) }
    await model.open()

    XCTAssertEqual(whenAsked?.state, .loading)
    XCTAssertEqual(whenAsked?.hasPackage, false)
  }

  func testLoad_ForgetsThePaymentOnceTheServerGivesAccess() async throws {
    let answers: [(Result<FilingPackPreviewResponse, Error>, isForgotten: Bool)] = try [
      (.success(Self.decodePreview()), true),
      (.failure(TaxServiceError.http(statusCode: 409, message: nil)), true),
      (.failure(TaxServiceError.http(statusCode: 422, message: nil)), true),
      (Self.locked, false), (Self.broken, false), (Self.offline, false)
    ]
    for (answer, isForgotten) in answers {
      billing.paidYears = [2025]
      let (model, _) = makeSheet([answer], polls: 1)
      await model.open()

      XCTAssertEqual(billing.paidYears.isEmpty, isForgotten, "\(model.state)")
      XCTAssertEqual(model.isAwaitingPack, !isForgotten, "\(model.state)")
    }
  }

  func testLoad_IgnoresTheAnswerForAnotherYear() async throws {
    let results: [Result<FilingPackPreviewResponse, Error>] = try [
      .success(Self.decodePreview()), .failure(URLError(.timedOut)),
      .failure(TaxServiceError.http(statusCode: 402, message: nil))
    ]
    for result in results {
      let service = FilingPackServiceMock()
      service.previewResult = result
      let model = TaxFilingPackViewModel(service: service, billing: TaxPackBillingFake(), taxYear: 2025)
      service.onPreview = { model.taxYear = 2024 }

      await model.load()

      XCTAssertEqual(model.state, .loading)
    }
  }

  func testPaymentReceived_HasPortuguese() throws {
    let path = try XCTUnwrap(Bundle.main.path(forResource: "pt-PT", ofType: "lproj"))
    let portuguese = try XCTUnwrap(Bundle(path: path))
    let key = TaxFilingPackSheet.paymentReceived.key
    XCTAssertEqual(key, "Payment received. Your tax pack will appear shortly.")
    XCTAssertEqual(
      portuguese.localizedString(forKey: key, value: nil, table: nil),
      "Pagamento recebido. O seu pacote fiscal aparecerá em breve."
    )
  }

  func testDefaultTaxYear_FlipsFromLastYearToThisYearInJuly() async throws {
    await Task.yield()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
    let day = { (y: Int, m: Int, d: Int) in calendar.date(from: DateComponents(year: y, month: m, day: d))! }

    XCTAssertEqual(
      TaxFilingPackViewModel.defaultTaxYear(on: day(2026, 3, 15), calendar: calendar),
      2025,
      "filing window: last year's return"
    )
    XCTAssertEqual(TaxFilingPackViewModel.defaultTaxYear(on: day(2026, 6, 30), calendar: calendar), 2025)
    XCTAssertEqual(
      TaxFilingPackViewModel.defaultTaxYear(on: day(2026, 7, 1), calendar: calendar),
      2026,
      "season closed: the year in progress"
    )
    XCTAssertEqual(TaxFilingPackViewModel.defaultTaxYear(on: day(2026, 9, 3), calendar: calendar), 2026)

    XCTAssertTrue(TaxFilingPackViewModel.isYearOpen(2026, on: day(2026, 9, 3), calendar: calendar))
    XCTAssertFalse(TaxFilingPackViewModel.isYearOpen(2025, on: day(2026, 9, 3), calendar: calendar))
  }

  // MARK: - Fixture

  /// Shape of `GET /v1/tax/filing/preview` as the backend's
  /// FilingPackService.previewResponse emits it (Decimal summary values as
  /// JSON numbers, rows pre-formatted as strings).
  private static let previewJSON = """
  {
    "jurisdiction": "PT",
    "taxYear": 2025,
    "reportingCurrency": "EUR",
    "formName": "IRS Modelo 3 — Anexo J",
    "rulePackVersion": "PT-2026.2",
    "sections": [
      {
        "id": "anexo-j-9.2A",
        "title": "Quadro 9.2A — Alienação onerosa de partes sociais e outros valores mobiliários",
        "columns": ["Código", "País", "Real. ano", "Real. mês", "Valor realização", "Aq. ano", "Aq. mês", "Valor aquisição", "Despesas"],
        "rows": [["G01", "840", "2025", "09", "1362.73", "2025", "02", "909.09", "0.91"]],
        "totals": {"gain": 453.64},
        "notes": ["Método de apuramento: FIFO (art. 43.º CIRS)."]
      },
      {
        "id": "anexo-j-8A",
        "title": "Quadro 8A — Rendimentos de capitais (categoria E)",
        "columns": ["Código", "País", "Rendimento bruto", "Imposto pago no estrangeiro", "Retido em Portugal"],
        "rows": [["E11", "840", "90.91", "13.64", "0.00"]],
        "totals": {"gross": 90.91, "withholding": 13.64},
        "notes": []
      },
      {
        "id": "unsupported",
        "title": "Verificar manualmente",
        "columns": ["Referência", "Motivo", "Ganho"],
        "rows": [],
        "totals": {},
        "notes": []
      }
    ],
    "summary": {"totalGain": 453.64, "totalDividendsGross": 90.91, "totalWithholding": 13.64},
    "disclaimer": "Prepared from your imported trades and dividends. Norviq is not a tax adviser; verify against your broker statements before filing.",
    "disposalCount": 1,
    "dividendCount": 1,
    "unsupportedCount": 0
  }
  """

  private static func decodePreview() throws -> FilingPackPreviewResponse {
    try JSONDecoder().decode(FilingPackPreviewResponse.self, from: Data(previewJSON.utf8))
  }
}

private enum FilingPackServiceMockError: Error {
  case unexpected
}

@MainActor
private final class TaxPackBillingFake: TaxPackBilling {
  nonisolated deinit {}

  var paidYears: Set<Int> = []
  var isCharged = true
  var holdsPurchase = false
  var onAsked: () -> Void = {}
  private(set) var purchases = 0
  private(set) var asked: [Int] = []

  func taxPackPackage(taxYear: Int) async -> Package? {
    let product = TestStoreProduct(
      localizedTitle: "Pack", price: 20, localizedPriceString: "$20.00",
      productIdentifier: BillingManager.taxPackProductID(taxYear: taxYear), productType: .consumable,
      localizedDescription: "Pack"
    )
    return Package(
      identifier: "\(taxYear)", packageType: .custom, storeProduct: product.toStoreProduct(),
      offeringIdentifier: "default", webCheckoutUrl: nil
    )
  }

  func purchaseTaxPack(_ package: Package) async -> Bool {
    purchases += 1
    while holdsPurchase { await Task.yield() }
    if isCharged, let year = Int(package.identifier) { paidYears.insert(year) }
    return isCharged
  }

  func isTaxPackPaid(taxYear: Int) async -> Bool {
    asked.append(taxYear)
    onAsked()
    return paidYears.contains(taxYear)
  }

  func forgetTaxPack(taxYear: Int) { paidYears.remove(taxYear) }
}

/// Only the two calls the filing pack sheet makes are configurable; every
/// other TaxServiceProtocol member fails loudly so a stray call shows up.
final class FilingPackServiceMock: TaxServiceProtocol, @unchecked Sendable {
  var previewResult: Result<FilingPackPreviewResponse, Error> = .failure(FilingPackServiceMockError.unexpected)
  /// Consumed first, one per call, before falling back to `previewResult`.
  var previewQueue: [Result<FilingPackPreviewResponse, Error>] = []
  var createReportResult: Result<TaxReportResponse, Error> = .failure(FilingPackServiceMockError.unexpected)
  var previewTaxYears: [Int] = []
  var onPreview: @MainActor () -> Void = {}
  var createReportRequests: [TaxReportRequest] = []

  func filingPreview(taxYear: Int) async throws -> FilingPackPreviewResponse {
    previewTaxYears.append(taxYear)
    await onPreview()
    if !previewQueue.isEmpty {
      return try previewQueue.removeFirst().get()
    }
    return try previewResult.get()
  }

  func createReport(_ request: TaxReportRequest) async throws -> TaxReportResponse {
    createReportRequests.append(request)
    return try createReportResult.get()
  }

  func dashboard(jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws -> TaxDashboardResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func profileContext(jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws -> TaxProfileContextResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func saveProfile(_: TaxProfileRequest) async throws -> TaxProfileResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func saveMarketAdmission(instrumentId _: String, status _: TaxMarketAdmissionStatus) async throws -> TaxInstrumentMarketOption {
    throw FilingPackServiceMockError.unexpected
  }

  func saveFundClassification(instrumentId _: String, classification _: TaxFundClassification) async throws -> TaxInstrumentMarketOption {
    throw FilingPackServiceMockError.unexpected
  }

  func saveFundAnnualInput(_: TaxFundAnnualInputRequest) async throws -> TaxFundAdvanceLumpSumResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func fundAnnualInput(accountId _: String, instrumentId _: String, calculationYear _: Int) async throws -> TaxFundAdvanceLumpSumResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func createScenario(_: TaxScenarioRequest, jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws -> TaxScenarioResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func createActionPlan(_: TaxActionPlanRequest) async throws -> TaxActionPlanResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func actionPlans() async throws -> [TaxActionPlanResponse] {
    throw FilingPackServiceMockError.unexpected
  }

  func transitionActionPlan(id _: String, request _: TaxActionPlanTransitionRequest) async throws -> TaxActionPlanResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func createLocationScenario(_: TaxLocationScenarioRequest, jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws -> TaxLocationScenarioResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func createPlacementPlan(_: TaxPlacementPlanRequest) async throws -> TaxActionPlanResponse {
    throw FilingPackServiceMockError.unexpected
  }

  func dismissOpportunity(id _: String, jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws {
    throw FilingPackServiceMockError.unexpected
  }

  func restoreOpportunity(id _: String, jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws {
    throw FilingPackServiceMockError.unexpected
  }

  func notificationPreferences() async throws -> TaxNotificationPreferences {
    throw FilingPackServiceMockError.unexpected
  }

  func saveNotificationPreferences(_: TaxNotificationPreferences) async throws -> TaxNotificationPreferences {
    throw FilingPackServiceMockError.unexpected
  }

  func reports() async throws -> [TaxReportResponse] {
    throw FilingPackServiceMockError.unexpected
  }

  func downloadReport(_: TaxReportResponse) async throws -> URL {
    throw FilingPackServiceMockError.unexpected
  }

  func lossCarryforwards(jurisdiction _: TaxJurisdiction, taxYear _: Int) async throws -> TaxLossCarryforwardLedgerResponse {
    throw FilingPackServiceMockError.unexpected
  }
}
