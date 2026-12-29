import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// Text that is not a number must stop the save and say so. It used to be
/// saved as 0, as "none" or as the old value, or its row was left out.
@MainActor
final class UnreadableNumberTests: XCTestCase {
  private let portugal = Locale(identifier: "pt_PT")
  private let unitedStates = Locale(identifier: "en_US")
  private let unreadable = ["abc", "12,,50"]

  // MARK: - Optional fields

  func testABlankOptionalFieldIsNoneAndAnUnreadableOneIsAnError() throws {
    for blank in ["", "  "] {
      XCTAssertNil(try MoneyInputParser.optional(blank) { MoneyInputParser.parse($0) })
    }
    XCTAssertEqual(try MoneyInputParser.optional("12") { MoneyInputParser.parse($0) }, 12)
    for text in unreadable {
      XCTAssertThrowsError(try MoneyInputParser.optional(text) { MoneyInputParser.parse($0) }) { error in
        XCTAssertEqual(error as? UnreadableNumber, UnreadableNumber(text: text))
        XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription)
      }
    }
  }

  // MARK: - Manual import

  func testManualImportSendsNothingWhenANumberCannotBeRead() async {
    for text in unreadable {
      for entry in [
        ManualEntry(symbol: "MSFT", quantity: text, price: "10"),
        ManualEntry(symbol: "MSFT", quantity: "1", price: text)
      ] {
        var sent: [[StockRequest]] = []
        let viewModel = ManualImportViewModel { requests in
          sent.append(requests)
          return BulkStockResponse(created: requests.count, failed: 0, results: [])
        }
        viewModel.entries = [ManualEntry(symbol: "AAPL", quantity: "2", price: "150"), entry]
        do {
          _ = try await viewModel.importEntries()
          XCTFail("\(entry.quantity) at \(entry.price) was accepted")
        } catch {
          XCTAssertEqual(error as? UnreadableNumber, UnreadableNumber(text: text))
        }
        XCTAssertTrue(sent.isEmpty, "\(sent)")
        XCTAssertEqual(viewModel.buildPositions().map(\.symbol), ["AAPL"], "the count shows only rows that can be sent")
      }
    }
  }

  func testManualImportStillIgnoresRowsThatAreNotFilledIn() async throws {
    var sent: [[StockRequest]] = []
    let viewModel = ManualImportViewModel { requests in
      sent.append(requests)
      return BulkStockResponse(created: requests.count, failed: 0, results: [])
    }
    viewModel.entries = [
      ManualEntry(symbol: "AAPL", quantity: "2", price: ""),
      ManualEntry(symbol: "", quantity: "", price: ""),
      ManualEntry(symbol: "TSLA", quantity: "", price: "")
    ]
    let positions = try await viewModel.importEntries()
    XCTAssertEqual(positions.map(\.symbol), ["AAPL"])
    XCTAssertEqual(sent.first?.map(\.buyPrice), [0])
  }

  // MARK: - Budget setup

  func testBudgetSetupSendsNothingWhenAnExpenseCannotBeRead() async {
    for text in unreadable {
      let service = BudgetSetupService()
      let viewModel = ExpenseBudgetSetupViewModel(expensesService: service)
      viewModel.monthlyIncome = "5000"
      viewModel.expenses = [
        ExpenseEntry(title: "Rent", amount: "1200"),
        ExpenseEntry(title: "Gym", amount: text)
      ]
      do {
        try await viewModel.createBudgetSnapshot()
        XCTFail("\(text) was accepted")
      } catch {
        XCTAssertEqual(error as? UnreadableNumber, UnreadableNumber(text: text))
      }
      XCTAssertEqual(service.requests, 0)
    }
  }

  // MARK: - Tax

  private func taxFields() -> TaxProfileNumberFields {
    var fields = TaxProfileNumberFields()
    fields.estimatedIncome = "50000"
    fields.primaryRate = "28"
    fields.shortTermRate = "35"
    fields.longTermRate = "15"
    return fields
  }

  func testATaxProfileWithAnUnreadableNumberCannotBeSaved() {
    XCTAssertNotNil(taxFields().values(for: .portugal))
    XCTAssertNotNil(taxFields().values(for: .unitedStates))
    let always: [WritableKeyPath<TaxProfileNumberFields, String>] = [
      \.estimatedIncome, \.remainingAllowance, \.shortLossCarryover, \.longLossCarryover
    ]
    let cases: [(TaxJurisdiction, [WritableKeyPath<TaxProfileNumberFields, String>])] = [
      (.portugal, always + [\.primaryRate]),
      (.unitedStates, always + [\.shortTermRate, \.longTermRate]),
      (.germany, always)
    ]
    for (jurisdiction, keyPaths) in cases {
      for keyPath in keyPaths {
        for text in unreadable {
          var fields = taxFields()
          fields[keyPath: keyPath] = text
          XCTAssertNil(fields.values(for: jurisdiction, locale: portugal), "\(text) in \(keyPath) for \(jurisdiction)")
        }
      }
    }
  }

  func testBlankTaxCarryoversAreNone() throws {
    let values = try XCTUnwrap(taxFields().values(for: .germany))
    XCTAssertEqual(values.shortLossCarryover, 0)
    XCTAssertEqual(values.longLossCarryover, 0)
    XCTAssertNil(values.remainingAllowance)
  }

  func testAnUntouchedTaxProfileKeepsItsNumbers() throws {
    func decimal(_ text: String) throws -> Decimal { try XCTUnwrap(Decimal(string: text)) }
    let profile = try TaxProfileRequest(
      jurisdiction: .unitedStates,
      taxYear: 2026,
      filingStatus: .single,
      reportingCurrency: "USD",
      estimatedTaxableIncome: decimal("1234.567"),
      shortTermCapitalGainsRate: decimal("0.01085"),
      longTermCapitalGainsRate: decimal("0.12345"),
      priorShortTermLossCarryover: decimal("0.125"),
      priorLongTermLossCarryover: decimal("3000.25"),
      members: [],
      accounts: []
    )
    for locale in [portugal, unitedStates] {
      let fields = TaxProfileNumberFields(profile: profile, locale: locale)
      let values = try XCTUnwrap(fields.values(for: .unitedStates, locale: locale), locale.identifier)
      XCTAssertEqual(values.estimatedIncome, profile.estimatedTaxableIncome, locale.identifier)
      XCTAssertEqual(values.shortTermRate, profile.shortTermCapitalGainsRate, locale.identifier)
      XCTAssertEqual(values.longTermRate, profile.longTermCapitalGainsRate, locale.identifier)
      XCTAssertEqual(values.shortLossCarryover, profile.priorShortTermLossCarryover, locale.identifier)
      XCTAssertEqual(values.longLossCarryover, profile.priorLongTermLossCarryover, locale.identifier)
    }
  }

  func testTheTaxAlertMinimumIsNoneOnlyWhenBlank() throws {
    XCTAssertNil(try TaxSettingsSheet.minimumBenefit("", locale: portugal))
    XCTAssertEqual(try TaxSettingsSheet.minimumBenefit("250,50", locale: portugal), Decimal(string: "250.5"))
    for text in unreadable {
      XCTAssertThrowsError(try TaxSettingsSheet.minimumBenefit(text, locale: portugal), text)
    }
    let stored = try XCTUnwrap(Decimal(string: "0.125"))
    for locale in [portugal, unitedStates] {
      let prefill = TaxSettingsSheet.minimumBenefitText(stored, locale: locale)
      XCTAssertEqual(try TaxSettingsSheet.minimumBenefit(prefill, locale: locale), stored, prefill)
    }
  }

  // MARK: - Forecast

  func testAForecastWithAnUnreadableAmountIsNotSaved() async {
    for text in unreadable {
      for amounts in [
        ForecastAmountFields(income: text),
        ForecastAmountFields(spending: text),
        ForecastAmountFields(target: text)
      ] {
        let service = AutomationService()
        let model = ForecastViewModel(service: service)
        await model.save(
          existingID: nil, portfolioID: "p1", name: "Plan", baseCurrency: "EUR", horizon: 12, pathCount: 100,
          amounts: amounts, incomeGrowth: 0, spendingGrowth: 0, inflation: 0, includeCash: true, includeCrypto: false
        )
        XCTAssertEqual(service.saves, 0, "\(amounts)")
        XCTAssertEqual(model.errorMessage, UnreadableNumber(text: text).localizedDescription)
      }
    }
  }

  // MARK: - Scenarios

  func testARiskProfileWithAnUnreadableNumberIsNotSaved() async {
    for text in unreadable {
      for numbers in [[text, "", ""], ["", text, ""], ["", "", text]] {
        let model = ScenarioPlanningViewModel(service: ScenarioPlanningTests.ServiceMock())
        await model.saveRiskProfile(
          holdingID: UUID(), category: "bond", sector: "", region: "", benchmark: "",
          manualValue: numbers[0], duration: numbers[1], convexity: numbers[2]
        )
        XCTAssertTrue(model.riskProfiles.isEmpty, "\(numbers)")
        XCTAssertEqual(model.errorMessage, UnreadableNumber(text: text).localizedDescription)
      }
    }
  }

  func testRiskProfileNumbersMayBeBlankAndDurationIsACoefficient() async {
    let model = ScenarioPlanningViewModel(service: ScenarioPlanningTests.ServiceMock())
    await model.saveRiskProfile(
      holdingID: UUID(), category: "bond", sector: "", region: "", benchmark: "",
      manualValue: "1.234", duration: "4.125", convexity: "", locale: portugal
    )
    XCTAssertEqual(model.riskProfiles.first?.manualValue, 1_234)
    XCTAssertEqual(model.riskProfiles.first?.duration, 4.125)
    XCTAssertNil(model.riskProfiles.first?.convexity)
    XCTAssertNil(model.errorMessage)
  }

  // MARK: - Receipts and screenshots

  func testReceiptsAreNotAddedWhileASelectedLineIsIncomplete() async {
    for line in [
      ReceiptExpenseLine(title: "Milk", amount: "abc", pillar: .fundamentals, externalId: nil),
      ReceiptExpenseLine(title: "Milk", amount: "12,,50", pillar: .fundamentals, externalId: nil),
      ReceiptExpenseLine(title: "Milk", amount: "", pillar: .fundamentals, externalId: nil),
      ReceiptExpenseLine(title: " ", amount: "3", pillar: .fundamentals, externalId: nil)
    ] {
      let session = CountingSession()
      let viewModel = ReceiptBatchImportViewModel(
        client: ReceiptsHTTPClient(baseURL: Self.stubURL, session: session), budget: NoBudgets()
      )
      let bread = ReceiptExpenseLine(title: "Bread", amount: "2", pillar: .fundamentals, externalId: nil)
      viewModel.entries = [ReceiptBatchEntry(merchant: "Shop", lines: [bread, line])]
      await viewModel.commit()
      XCTAssertEqual(session.requests, 0, "\(line)")
      XCTAssertNotNil(viewModel.errorMessage)

      // Deselecting the line is the way out.
      viewModel.entries[0].lines[1].isIncluded = false
      await viewModel.commit()
      XCTAssertEqual(session.requests, 1, "\(line)")
    }
  }

  func testScreenshotRowsAreNotImportedWhileANumberCannotBeRead() async {
    for text in unreadable {
      for row in [
        ScreenshotImportRow(symbol: "MSFT", shares: text, buyPrice: "10"),
        ScreenshotImportRow(symbol: "MSFT", shares: "1", buyPrice: text)
      ] {
        let session = CountingSession()
        let viewModel = ScreenshotImportViewModel(
          portfolioListId: nil,
          brokerService: BrokerStub(session: session)
        )
        viewModel.rows = [ScreenshotImportRow(symbol: "AAPL", shares: "2", buyPrice: "150"), row]
        await viewModel.commit()
        XCTAssertEqual(session.requests, 0, "\(row)")
        XCTAssertEqual(viewModel.errorMessage, UnreadableNumber(text: text).localizedDescription)
      }
    }
  }

  // MARK: - Financing

  private func financing() -> FinancingPlannerViewModel {
    let model = FinancingPlannerViewModel()
    model.purchaseAmount = "20000"
    model.monthlyPayment = "350"
    return model
  }

  func testAFinancingOfferWithAnUnreadableNumberIsRefused() throws {
    let request = try financing().simulationRequest(locale: portugal)
    XCTAssertEqual(request.offers.first?.downPayment, 0)
    XCTAssertNil(request.offers.first?.effectiveAnnualRate)
    let fields: [ReferenceWritableKeyPath<FinancingPlannerViewModel, String>] = [
      \.purchaseAmount, \.downPayment, \.monthlyPayment, \.nominalRate, \.effectiveRate
    ]
    for field in fields {
      for text in unreadable {
        let model = financing()
        model[keyPath: field] = text
        XCTAssertThrowsError(try model.simulationRequest(locale: portugal), "\(text) in \(field)")
      }
    }
  }

  func testFinancingRatesReadALoneDotAsDecimal() throws {
    let model = financing()
    model.nominalRate = "4.125"
    model.effectiveRate = "4,375"
    model.downPayment = "1.500"
    let offer = try XCTUnwrap(try model.simulationRequest(locale: portugal).offers.first)
    XCTAssertEqual(offer.nominalAnnualRate, 4.125)
    XCTAssertEqual(offer.effectiveAnnualRate, 4.375)
    XCTAssertEqual(offer.downPayment, 1_500)
  }

  func testARateShiftIsAWholeNumberSoItsSeparatorGroups() {
    XCTAssertEqual(parseScenarioRateShift("1,000", locale: unitedStates), 1_000)
    XCTAssertEqual(parseScenarioRateShift("1.000", locale: portugal), 1_000)
    XCTAssertEqual(parseScenarioRateShift("-1,000", locale: unitedStates), -1_000)
    XCTAssertEqual(parseScenarioRateShift("-25", locale: portugal), -25)
    XCTAssertEqual(parseScenarioRateShift("12.5", locale: unitedStates), 12.5)
    XCTAssertNil(parseScenarioRateShift("6,000", locale: unitedStates), "above the limit")
    XCTAssertNil(parseScenarioRateShift("abc", locale: unitedStates))
  }

  // MARK: - Smart screens

  private func save(_ comparison: String, _ model: ScreensViewModel) async {
    await model.save(
      existingID: "s1", name: "Screen", listIDs: ["l1"], logicalOperator: "all",
      groups: [.init(conditions: [.init(metric: "price", comparison: comparison, value: "50,000")])], alerts: false
    )
  }

  /// Without the unit there is no telling whether "50,000" is grouped.
  func testAThresholdIsNotSavedWhileItsUnitIsUnknown() async throws {
    let service = AutomationService()
    service.savedScreens = [
      WatchlistScreenWire(
        id: "s1", name: "Screen", watchlistListIds: ["l1"], logicalOperator: "all", groups: [], alertsEnabled: false,
        lastEvaluatedAt: nil
      )
    ]
    service.catalog = .failure(URLError(.notConnectedToInternet))
    let model = ScreensViewModel(service: service)
    await model.load()
    XCTAssertEqual(model.screens.map(\.id), ["s1"], "the screens did load and can be edited")

    await save("greater_than", model)
    XCTAssertTrue(service.screenSaves.isEmpty, "\(service.screenSaves)")
    let message = try XCTUnwrap(model.errorMessage)
    XCTAssertNotEqual(message, AutomationService.Unused().localizedDescription)

    // A trend has no number to misread.
    await save("improving", model)
    XCTAssertEqual(service.screenSaves.count, 1)

    service.catalog = .success([
      ScreenMetricWire(
        id: "price", label: "Price", category: "price", supportedPeriods: ["annual"],
        supportedComparisons: ["greater_than"], unit: "currency", favorableDirection: nil
      )
    ])
    await model.load()
    await save("greater_than", model)
    XCTAssertEqual(service.screenSaves.count, 2)
    XCTAssertEqual(service.screenSaves.last?.groups.first?.conditions.first?.value, MoneyInputParser.parse("50,000"))
  }

  // MARK: - Holdings

  /// The server adds a new holding to the one already there, so -5 would sell.
  func testANewHoldingNeedsAQuantityAboveZero() {
    for text in ["-5", "0", "0,0", "\u{2212}0,5"] {
      XCTAssertNil(HoldingNumberFields(quantity: text, price: "10").parsedAsNew(locale: portugal), text)
    }
    let fields = HoldingNumberFields(quantity: "0,5", price: "1.250,75")
    XCTAssertEqual(fields.parsedAsNew(locale: portugal)?.quantity, 0.5)
    XCTAssertEqual(fields.parsedAsNew(locale: portugal)?.price, 1_250.75)
  }

  /// An airdrop or a gift costs nothing. A blank price is still a missing one.
  func testANewHoldingCanBeFreeButNotBelowZero() {
    for text in ["0", "0,00"] {
      XCTAssertEqual(HoldingNumberFields(quantity: "10", price: text).parsedAsNew(locale: portugal)?.price, 0, text)
    }
    for text in ["-5", "\u{2212}0,5", ""] {
      XCTAssertNil(HoldingNumberFields(quantity: "10", price: text).parsedAsNew(locale: portugal), text)
    }
  }

  func testHoldingFieldsRefuseUnreadableTextAndKeepASign() {
    for text in unreadable + [""] {
      XCTAssertNil(HoldingNumberFields(quantity: text, price: "10").parsed(locale: portugal), text)
      XCTAssertNil(HoldingNumberFields(quantity: "10", price: text).parsed(locale: portugal), text)
    }
    for locale in [portugal, unitedStates] {
      let fields = HoldingNumberFields(quantity: -12.5, price: -0.125, locale: locale)
      XCTAssertEqual(fields.parsed(locale: locale)?.quantity, -12.5, locale.identifier)
      XCTAssertEqual(fields.parsed(locale: locale)?.price, -0.125, locale.identifier)
    }
  }

  // MARK: - Prefills built by a view

  func testExpenseFormsPrefillATextTheyReadBack() {
    let template = RecurringTemplateResponse.amount(1_234.565)
    for locale in [portugal, unitedStates] {
      for (name, text, value) in [
        ("budget", NetSalaryEditorSheet.amountText(for: 0.125, locale: locale), 0.125),
        ("spend", RecordSpendSheet.amountText(for: 0.000_05, locale: locale), 0.000_05),
        ("recurring", RecurringTemplateEditorSheet.amountText(for: template, locale: locale), 1_234.565)
      ] {
        XCTAssertEqual(MoneyInputParser.parse(text, locale: locale), value, "\(name): \"\(text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(RecordSpendSheet.amountText(for: nil), "")
    XCTAssertEqual(RecurringTemplateEditorSheet.amountText(for: nil), "")
  }

  private static let stubURL = URL(string: "http://stub.invalid")!
}

private extension RecurringTemplateResponse {
  static func amount(_ amount: Double) -> RecurringTemplateResponse {
    RecurringTemplateResponse(id: "t1", title: "Rent", amount: amount, pillar: .fundamentals, frequency: .monthly)
  }
}

@MainActor
private struct NoBudgets: ReceiptBudgetProviding {
  func knownBudgetCurrency(on _: Date) -> String? { nil }
  func lookUpBudgetCurrency(on _: Date, fresh _: Bool) async throws -> String? { nil }
  func changeBudgetCurrency(on _: Date, to _: String) async throws -> String? { nil }
}

/// Counts requests and answers none.
private final class CountingSession: HTTPClientSession, @unchecked Sendable {
  nonisolated deinit {}

  private(set) var requests = 0

  func data(for _: URLRequest) async throws -> (Data, URLResponse) {
    requests += 1
    throw URLError(.notConnectedToInternet)
  }
}

@MainActor
private final class BudgetSetupService: ExpenseBudgetSetupServicing, @unchecked Sendable {
  nonisolated deinit {}

  private(set) var requests = 0

  func createBudgetSnapshot(request: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse {
    requests += 1
    return BudgetSnapshotResponse(
      id: "s1", monthStart: request.monthStart, netSalary: request.netSalary, targetShares: request.targetShares
    )
  }

  func createExpense(request _: ExpenseRequest) async throws -> ExpenseResponse {
    requests += 1
    throw URLError(.badServerResponse)
  }
}

@MainActor
private struct BrokerStub: BrokerServicing {
  let session: CountingSession

  func listConnections() async throws -> [BrokerConnectionResponse] { [] }
  func disconnectIBKR() async throws -> BrokerConnectionResponse { throw URLError(.unsupportedURL) }
  func previewCsvImport(provider _: String, portfolioListId _: String?, csvData _: Data) async throws -> CsvImportPreviewResponse {
    throw URLError(.unsupportedURL)
  }

  func commitCsvImport(
    provider _: String, portfolioListId _: String?, csvData _: Data, confirmMergeExisting _: Bool
  ) async throws -> CsvImportCommitResponse {
    throw URLError(.unsupportedURL)
  }

  func previewScreenshotImport(
    provider _: String, portfolioListId _: String?, images _: [ScreenshotUploadImage]
  ) async throws -> ScreenshotImportPreviewResponse {
    throw URLError(.unsupportedURL)
  }

  func commitScreenshotImport(_: ScreenshotImportCommitRequest) async throws -> CsvImportCommitResponse {
    _ = try await session.data(for: URLRequest(url: URL(string: "http://stub.invalid")!))
    throw URLError(.unsupportedURL)
  }
}

@MainActor
private final class AutomationService: WealthAutomationServicing, @unchecked Sendable {
  nonisolated deinit {}

  private(set) var saves = 0
  struct Unused: Error {}
  var savedScreens: [WatchlistScreenWire] = []
  var catalog: Result<[ScreenMetricWire], any Error> = .success([])
  private(set) var screenSaves: [WatchlistScreenUpsertWire] = []

  func createForecast(portfolioID _: String, request _: ForecastUpsertWire) async throws -> ForecastDefinitionWire {
    saves += 1
    throw Unused()
  }

  func updateForecast(id _: String, request _: ForecastUpsertWire) async throws -> ForecastDefinitionWire {
    saves += 1
    throw Unused()
  }

  func portfolioLists() async throws -> [AutomationListOption] { [] }
  func watchlistLists() async throws -> [AutomationListOption] { [] }
  func forecasts() async throws -> [ForecastDefinitionWire] { [] }
  func forecastDefaults() async throws -> ForecastDefaultsWire { throw Unused() }
  func deleteForecast(id _: String) async throws {}
  func runForecast(id _: String) async throws -> ForecastRunWire { throw Unused() }
  func screens() async throws -> [WatchlistScreenWire] { savedScreens }
  func screenCatalog() async throws -> [ScreenMetricWire] { try catalog.get() }
  func createScreen(_: WatchlistScreenUpsertWire) async throws -> WatchlistScreenWire { throw Unused() }
  func updateScreen(id _: String, request: WatchlistScreenUpsertWire) async throws -> WatchlistScreenWire {
    screenSaves.append(request)
    throw Unused()
  }

  func deleteScreen(id _: String) async throws {}
  func evaluateScreen(id _: String) async throws -> ScreenEvaluationWire { throw Unused() }
  func screenHistory(id _: String) async throws -> [ScreenEvaluationWire] { [] }
  func rebalancingPolicy(portfolioID _: String) async throws -> RebalancingPolicyWire? { nil }
  func saveRebalancingPolicy(portfolioID _: String, request _: RebalancingPolicyUpsertWire) async throws -> RebalancingPolicyWire {
    throw Unused()
  }

  func previewRebalancing(portfolioID _: String) async throws -> RebalancePreviewWire { throw Unused() }
  func rebalanceEvents(portfolioID _: String) async throws -> [RebalanceEventWire] { [] }
  func confirmRebalanceEvent(portfolioID _: String, eventID _: String) async throws -> RebalanceEventWire { throw Unused() }
  func dismissRebalanceEvent(portfolioID _: String, eventID _: String) async throws -> RebalanceEventWire { throw Unused() }
  func notifications(cursor _: String?) async throws -> NotificationPageWire { throw Unused() }
  func markNotificationRead(id _: String) async throws {}
  func markAllNotificationsRead() async throws {}
}
