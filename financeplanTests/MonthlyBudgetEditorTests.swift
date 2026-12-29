import XCTest

@testable import financeplan

/// The sheet "Adjust monthly budget": what it shows, sends and keeps.
@MainActor
final class MonthlyBudgetEditorTests: XCTestCase {
  nonisolated deinit {}

  private static let month = Date(timeIntervalSince1970: 1_775_000_000)
  private static let dollars = ShownBudget(id: "april", currency: "USD", netSalary: 3000)
  private static let euros = ShownBudget(id: "april", currency: "EUR", netSalary: 1800)

  private func makeEditor(_ store: StubBudgetStore) -> MonthlyBudgetEditor {
    MonthlyBudgetEditor(month: Self.month, store: store, locale: Locale(identifier: "en_US"))
  }

  // MARK: - Opening

  func testAKnownBudgetShowsAtOnce() async {
    let store = StubBudgetStore(known: Self.dollars)
    let editor = makeEditor(store)
    XCTAssertEqual(editor.currency, "USD")
    XCTAssertEqual(editor.amountText, "3000")
    XCTAssertTrue(editor.canSave)
    await editor.load()
    XCTAssertEqual(store.lookUps, 0)
  }

  func testWithoutAKnownBudgetNothingCanBeSavedUntilItIsLoaded() async {
    let store = StubBudgetStore(known: nil)
    let editor = makeEditor(store)
    XCTAssertFalse(editor.canSave)
    await editor.save()
    await editor.load()
    XCTAssertTrue(editor.didLoadFail)
    XCTAssertFalse(editor.canSave)
    // Typing must not hide the way to try again.
    editor.amountText = "1"
    editor.amountText = "0"
    XCTAssertTrue(editor.didLoadFail)
    await editor.save()
    XCTAssertEqual(store.saves, [])

    store.lookUp = .success(Self.euros)
    await editor.load()
    XCTAssertFalse(editor.didLoadFail)
    XCTAssertEqual(editor.currency, "EUR")
    XCTAssertEqual(editor.amountText, "1800")
    XCTAssertTrue(editor.canSave)
  }

  func testAnAmountTypedWhileTheBudgetLoadsStays() async {
    let store = StubBudgetStore(known: nil)
    store.lookUp = .success(Self.euros)
    let editor = makeEditor(store)
    editor.amountText = "2500"
    await editor.load()
    XCTAssertEqual(editor.amountText, "2500")
    XCTAssertEqual(editor.currency, "EUR")
  }

  // MARK: - Saving

  func testOnlyAChangedCurrencyIsSent() async {
    let store = StubBudgetStore(known: Self.dollars)
    let editor = makeEditor(store)
    editor.amountText = "2,500.50"
    editor.currency = "EUR"
    XCTAssertTrue(editor.isCurrencyChanged)
    editor.currency = "USD"
    XCTAssertFalse(editor.isCurrencyChanged)
    await editor.save()
    XCTAssertEqual(store.saves, [.init(amount: 2500.5, currency: nil, month: Self.month, shown: Self.dollars)])
    XCTAssertTrue(editor.isSaved)

    let other = makeEditor(store)
    other.currency = "EUR"
    await other.save()
    XCTAssertEqual(store.saves.last, .init(amount: 3000, currency: "EUR", month: Self.month, shown: Self.dollars))
  }

  func testASecondTapSavesNothing() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.isHeld = true
    let editor = makeEditor(store)
    let first = Task { await editor.save() }
    while store.saves.isEmpty { await Task.yield() }
    XCTAssertTrue(editor.isSaving)
    XCTAssertFalse(editor.canSave)
    XCTAssertFalse(editor.isSaved, "The sheet would close before the save has succeeded")
    await editor.save()
    store.release()
    await first.value
    XCTAssertTrue(editor.isSaved)
    XCTAssertFalse(editor.isSaving)
    // The sheet takes a moment to close.
    XCTAssertFalse(editor.canSave)
    await editor.save()
    XCTAssertEqual(store.saves.count, 1)
  }

  func testAFailureKeepsWhatWasTypedAndSaysWhy() async {
    for (error, problem) in [
      (NetSalaryUpdateError.lookupFailed, MonthlyBudgetEditor.Problem.lookupFailed), (.notSaved, .notSaved)
    ] {
      let store = StubBudgetStore(known: Self.dollars)
      store.outcome = .failure(error)
      let editor = makeEditor(store)
      editor.amountText = "2500"
      editor.currency = "EUR"
      await editor.save()
      XCTAssertEqual(editor.problem, problem)
      XCTAssertEqual(editor.amountText, "2500")
      XCTAssertEqual(editor.currency, "EUR")
      XCTAssertTrue(editor.isCurrencyChanged)
      XCTAssertFalse(editor.isSaved)
      XCTAssertTrue(editor.canSave)

      store.outcome = .success(.saved)
      await editor.save()
      XCTAssertNil(editor.problem)
      XCTAssertTrue(editor.isSaved)
    }
  }

  func testABudgetChangedElsewhereIsTakenOver() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.outcome = .success(.changedElsewhere(Self.euros))
    let editor = makeEditor(store)
    editor.amountText = "2500"
    await editor.save()
    XCTAssertEqual(editor.problem, .changedElsewhere)
    XCTAssertEqual(editor.amountText, "2500")
    XCTAssertEqual(editor.currency, "EUR", "Nothing was chosen, so the new one shows")
    XCTAssertFalse(editor.isCurrencyChanged)

    store.outcome = .success(.saved)
    await editor.save()
    XCTAssertEqual(store.saves.last, .init(amount: 2500, currency: nil, month: Self.month, shown: Self.euros))
  }

  func testAChoiceOfTheUsersOwnStaysWhenTheBudgetWasChangedElsewhere() async {
    for (choice, sent) in [("GBP", "GBP"), ("EUR", nil)] {
      let store = StubBudgetStore(known: Self.dollars)
      store.outcome = .success(.changedElsewhere(Self.euros))
      let editor = makeEditor(store)
      editor.currency = choice
      await editor.save()
      XCTAssertEqual(editor.problem, .changedElsewhere)
      XCTAssertEqual(editor.currency, choice)

      store.outcome = .success(.saved)
      await editor.save()
      XCTAssertEqual(store.saves.last?.currency, sent)
      XCTAssertEqual(store.saves.last?.shown, Self.euros)
    }
  }

  /// It was filled in by the sheet, so it follows the server. Written another way
  /// it is still the same amount.
  func testAnAmountTheUserDidNotChangeFollowsTheServer() async {
    let none = ShownBudget(id: nil, currency: "USD", netSalary: 0)
    for (known, typed) in [(Self.dollars, nil), (Self.dollars, "3,000.00"), (none, nil)] {
      let store = StubBudgetStore(known: known)
      store.outcome = .success(.changedElsewhere(Self.euros))
      let editor = makeEditor(store)
      if let typed { editor.amountText = typed }
      await editor.save()
      XCTAssertEqual(editor.problem, .changedElsewhere)
      XCTAssertEqual(editor.amountText, "1800")
      XCTAssertEqual(editor.currency, "EUR")

      store.outcome = .success(.saved)
      await editor.save()
      XCTAssertEqual(store.saves.last, .init(amount: 1800, currency: nil, month: Self.month, shown: Self.euros))
    }
  }

  /// Also when it is what the sheet had filled in before.
  func testAnAmountOfTheUsersOwnStaysHoweverOftenTheBudgetChanges() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.outcome = .success(.changedElsewhere(Self.euros))
    let editor = makeEditor(store)
    editor.amountText = "2500"
    await editor.save()
    editor.amountText = "3000"
    store.outcome = .success(.changedElsewhere(ShownBudget(id: "april", currency: "EUR", netSalary: 1900)))
    await editor.save()
    XCTAssertEqual(editor.amountText, "3000")
    XCTAssertEqual(store.saves.last?.amount, 3000)
  }

  // MARK: - After a lost answer

  func testABudgetThatWasSavedAfterAllCountsAsSaved() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.outcome = .failure(.notSaved)
    let editor = makeEditor(store)
    editor.amountText = "1800"
    editor.currency = "EUR"
    await editor.save()
    XCTAssertEqual(editor.problem, .notSaved)
    // Still lost while it cannot be looked up.
    store.outcome = .failure(.lookupFailed)
    await editor.save()
    store.outcome = .success(.changedElsewhere(Self.euros))
    await editor.save()
    XCTAssertTrue(editor.isSaved)
    XCTAssertNil(editor.problem)
  }

  func testAnotherBudgetAfterALostAnswerIsNotTakenForTheSavedOne() async {
    for (amount, currency) in [("1900", "EUR"), ("1800", "GBP")] {
      let store = StubBudgetStore(known: Self.dollars)
      store.outcome = .failure(.notSaved)
      let editor = makeEditor(store)
      editor.amountText = amount
      editor.currency = currency
      await editor.save()
      store.outcome = .success(.changedElsewhere(Self.euros))
      await editor.save()
      XCTAssertFalse(editor.isSaved)
      XCTAssertEqual(editor.problem, .changedElsewhere)
      XCTAssertEqual(editor.amountText, amount)
    }
  }

  /// The new budget was not stored. Only the latest one, which says what a new
  /// budget gets, is in that currency by now.
  func testAMonthWithoutABudgetDoesNotCountAsSaved() async {
    let store = StubBudgetStore(known: ShownBudget(id: nil, currency: "USD", netSalary: 0))
    store.outcome = .failure(.notSaved)
    let editor = makeEditor(store)
    editor.currency = "EUR"
    await editor.save()
    store.outcome = .success(.changedElsewhere(ShownBudget(id: nil, currency: "EUR", netSalary: 0)))
    await editor.save()
    XCTAssertFalse(editor.isSaved)
    XCTAssertEqual(editor.problem, .changedElsewhere)
  }

  func testWithoutALostAnswerTheUserIsAskedToSaveAgain() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.outcome = .success(.changedElsewhere(Self.euros))
    let editor = makeEditor(store)
    editor.amountText = "1800"
    editor.currency = "EUR"
    await editor.save()
    XCTAssertFalse(editor.isSaved)
    XCTAssertEqual(editor.problem, .changedElsewhere)
  }

  func testAnUnreadableAmountIsNotSent() async {
    let store = StubBudgetStore(known: Self.dollars)
    let editor = makeEditor(store)
    editor.amountText = "12,,5"
    await editor.save()
    XCTAssertEqual(editor.problem, .unreadableAmount)
    XCTAssertEqual(store.saves, [])
    editor.amountText = "12.5"
    XCTAssertNil(editor.problem)
  }

  // MARK: - The list of currencies

  func testTheListStartsWithTheStoredAndTheUsualCurrencies() {
    let english = Locale(identifier: "en_US")
    func codes(_ stored: String, device: String?) -> [String] {
      CurrencyOption.list(startingWith: [stored, device], locale: english).map(\.code)
    }
    XCTAssertEqual(Array(codes("CHF", device: "PLN").prefix(6)), ["CHF", "PLN", "EUR", "USD", "GBP", "BRL"])
    XCTAssertEqual(Array(codes("USD", device: "EUR").prefix(4)), ["USD", "EUR", "GBP", "BRL"])
    XCTAssertEqual(Array(codes("GBP", device: nil).prefix(4)), ["GBP", "EUR", "USD", "BRL"])
    let all = codes("USD", device: "EUR")
    XCTAssertEqual(Set(all).count, all.count)
    XCTAssertTrue(Set(Locale.commonISOCurrencyCodes).isSubset(of: all))
  }

  func testTheOtherCurrenciesAreSortedByTheirNameInTheAppsLanguage() throws {
    func names(_ identifier: String) -> [String] {
      CurrencyOption.list(startingWith: ["USD"], locale: Locale(identifier: identifier)).dropFirst(4).map(\.name)
    }
    let english = names("en_US")
    let portuguese = names("pt_PT")
    XCTAssertLessThan(try XCTUnwrap(english.firstIndex(of: "Swiss Franc (CHF)")), try XCTUnwrap(english.firstIndex(of: "Turkish Lira (TRY)")))
    let franc = try XCTUnwrap(portuguese.firstIndex { $0.contains("(CHF)") })
    let krone = try XCTUnwrap(portuguese.firstIndex { $0.contains("(DKK)") })
    XCTAssertTrue(portuguese[franc].lowercased().hasPrefix("franco"), portuguese[franc])
    XCTAssertLessThan(krone, franc)
  }

  func testAnUnknownCurrencyIsShownByItsCodeAndKept() async {
    let options = CurrencyOption.list(startingWith: ["XQQ", "EUR"], locale: Locale(identifier: "en_US"))
    XCTAssertEqual(options.first, CurrencyOption(code: "XQQ", name: "XQQ"))

    let store = StubBudgetStore(known: ShownBudget(id: "april", currency: "XQQ", netSalary: 3000))
    let editor = makeEditor(store)
    XCTAssertEqual(editor.currencyOptions.first?.code, "XQQ")
    await editor.save()
    XCTAssertEqual(store.saves.map(\.currency), [nil])
  }

  /// The picker has no row for a selection that is not in its list.
  func testTheListFollowsABudgetThatWasTakenOver() async {
    let store = StubBudgetStore(known: Self.dollars)
    store.outcome = .success(.changedElsewhere(ShownBudget(id: "april", currency: "XQQ", netSalary: 1)))
    let editor = makeEditor(store)
    XCTAssertEqual(editor.currencyOptions.first?.code, "USD")
    await editor.save()
    XCTAssertEqual(editor.currency, "XQQ")
    XCTAssertEqual(editor.currencyOptions.first?.code, "XQQ")
  }
}

@MainActor
private final class StubBudgetStore: MonthlyBudgetStore {
  nonisolated deinit {}

  struct Save: Equatable {
    let amount: Double
    let currency: String?
    let month: Date
    let shown: ShownBudget
  }

  var known: ShownBudget?
  var lookUp: Result<ShownBudget, NetSalaryUpdateError> = .failure(.lookupFailed)
  var outcome: Result<NetSalaryUpdate, NetSalaryUpdateError> = .success(.saved)
  /// A save waits for `release()`.
  var isHeld = false
  private(set) var lookUps = 0
  private(set) var saves: [Save] = []

  init(known: ShownBudget?) { self.known = known }

  func release() { isHeld = false }

  func shownBudget(on _: Date) -> ShownBudget? { known }

  func lookUpShownBudget(on _: Date) async throws -> ShownBudget {
    lookUps += 1
    return try lookUp.get()
  }

  func updateNetSalary(
    _ amount: Double, currency: String?, on month: Date, replacing shown: ShownBudget
  ) async throws -> NetSalaryUpdate {
    saves.append(Save(amount: amount, currency: currency, month: month, shown: shown))
    while isHeld { await Task.yield() }
    return try outcome.get()
  }
}
