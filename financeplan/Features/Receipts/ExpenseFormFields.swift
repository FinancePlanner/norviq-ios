import Foundation
import Observation
import StockPlanShared

/// The fields of Quick Add and Record Spend that a receipt scan can fill in, and
/// the currency the amount is in.
///
/// A scan replaces what the form or an earlier scan wrote. What the user typed or
/// picked stays.
@MainActor
@Observable
final class ExpenseFormFields {
  nonisolated deinit {}

  enum AmountState: Equatable {
    /// The amount is in the budget's currency.
    case budget
    /// A receipt was read, and the budget it belongs to is being looked up.
    case checking
    /// "Is your budget in EUR?"
    case question(String)
    /// The amount is in this currency, and needs an exchange rate.
    case foreign(String)
  }

  /// What a scan says about the amount's currency.
  enum CurrencyNote: Equatable {
    case receipt(String)
    case enterAmount(receipt: String, budget: String)
    /// The budget's currency could not be found out. Nil when the receipt does
    /// not say what it is in.
    case unchecked(String?)
  }

  /// What is sent when the form is saved.
  struct SavedAmount: Equatable {
    let amount: Double
    var foreignAmount: Double?
    var foreignCurrency: String?
    var exchangeRate: Double?
  }

  // MARK: - Fields

  var title: String
  var amountText: String {
    didSet {
      guard amountText != oldValue else { return }
      amountDate = currentDate
      isTypedAfterFailure = currenciesBeforeFailure[Self.month(of: currentDate)] != nil
    }
  }
  var notes: String
  /// How much one unit of the receipt's currency is in the budget's.
  var exchangeRateText = ""
  private(set) var receiptMetadata: ExpenseReceiptMetadata?

  /// Setting it is the user's choice, and drops the category, which belongs to
  /// the old pillar.
  var pillar: BudgetPillar {
    get { currentPillar }
    set {
      guard newValue != currentPillar else { return }
      currentPillar = newValue
      isPillarChosen = true
      suggestionBasis = nil
      setCategory(nil)
      isCategoryChosen = false
    }
  }

  /// Setting it is the user's choice, also of the pillar it was picked under.
  var categoryId: String? {
    get { currentCategoryId }
    set {
      guard newValue != currentCategoryId else { return }
      setCategory(newValue)
      isCategoryChosen = true
      isPillarChosen = true
    }
  }

  var occurredOn: Date {
    get { currentDate }
    set {
      guard newValue != currentDate else { return }
      let isOtherMonth = !Calendar(identifier: .gregorian).isDate(newValue, equalTo: currentDate, toGranularity: .month)
      currentDate = newValue
      isDateChosen = true
      // Every month has its own budget, which can be in another currency. A scan
      // that still waits may be looking up the receipt's month instead of this one.
      if pendingScan != nil || (isOtherMonth && receiptMetadata != nil) { startCheck() }
    }
  }

  /// The suggested category's name, for a form without a category list.
  private(set) var categoryName: String?
  /// Why the pillar was suggested. Nil when it was not, or the user changed it.
  private(set) var suggestionBasis: String?

  // MARK: - Currency

  private(set) var amountState = AmountState.budget
  private(set) var currencyNote: CurrencyNote?
  /// The answer to the open question is being saved or checked.
  private(set) var isAnswering = false
  private(set) var didAnswerFail = false
  /// Moves on when the date moves to another month after a scan, or to another
  /// day during one. The form then calls `checkBudget()`.
  private(set) var budgetCheckID = 0

  /// The currency of the budget the expense is saved to. Nil when unknown.
  var budgetCurrency: String? {
    switch budgetAnswer {
    case nil: budgetCurrency(on: currentDate)
    case let .known(code): code
    case .unavailable: nil
    }
  }

  /// The currency of the number in the amount field. Nil when unknown.
  var amountCurrency: String? {
    if case let .foreign(code) = amountState { return code }
    return budgetCurrency
  }

  /// The amount can wait for a lookup or an answer, and then says nothing yet.
  var isAmountLocked: Bool {
    switch amountState {
    case .checking, .question: true
    case .budget, .foreign: false
    }
  }

  /// Nil while the form cannot be saved: a foreign amount is never sent as if it
  /// were in the budget's currency.
  var savedAmount: SavedAmount? {
    guard !isAmountLocked, let amount = MoneyInputParser.parse(amountText, locale: locale) else { return nil }
    guard case let .foreign(code) = amountState else { return SavedAmount(amount: amount) }
    guard let rate = MoneyInputParser.parseRate(exchangeRateText, locale: locale), rate > 0,
          let converted = Self.cents(amount, times: rate) else { return nil }
    return SavedAmount(amount: converted, foreignAmount: amount, foreignCurrency: code, exchangeRate: rate)
  }

  // MARK: - Private state

  private enum BudgetAnswer: Equatable {
    /// Nil when the user has no budget at all.
    case known(String?)
    case unavailable
  }

  private struct Texts {
    var title: String
    var amountText: String
    var notes: String
  }

  private struct PendingScan {
    let scan: ReceiptScan
    let pillars: [BudgetPillar]
    let categories: [ExpenseCategoryResponse]?
  }

  private var currentPillar: BudgetPillar
  private var currentCategoryId: String?
  private var currentDate: Date
  private var budgetAnswer: BudgetAnswer?

  /// What the form started with: a scan without a value goes back to it.
  @ObservationIgnored private let start: Texts
  @ObservationIgnored private let startDate: Date
  @ObservationIgnored private let startPillar: BudgetPillar
  @ObservationIgnored private let startCategoryId: String?
  /// What the form or the last scan wrote. A text that differs is the user's.
  @ObservationIgnored private var written: Texts
  @ObservationIgnored private var isPillarChosen = false
  @ObservationIgnored private var isCategoryChosen = false
  @ObservationIgnored private var isDateChosen = false
  @ObservationIgnored private var pendingScan: PendingScan?
  /// The total of the last receipt, in its own currency.
  @ObservationIgnored private var receiptTotal = ""
  /// The currency of the number in the amount field, as of the last check. Nil
  /// before the first one, and when it was not found out.
  @ObservationIgnored private var fieldCurrency: String?
  /// What the server said about months the planner does not know. By month.
  @ObservationIgnored private var lookedUpCurrencies: [DateComponents: String] = [:]
  /// The date the form showed when the amount was entered.
  @ObservationIgnored private var amountDate: Date
  /// What budgets were in before a "Yes" that failed, after which the planner
  /// says it does not know. By month.
  @ObservationIgnored private var currenciesBeforeFailure: [DateComponents: String] = [:]
  /// Then nobody knows what the amount's budget was in.
  @ObservationIgnored private var isTypedAfterFailure = false
  /// The user would rather enter the budget's currency than an exchange rate.
  @ObservationIgnored private var isBudgetCurrencyChosen = false
  /// The two currencies the exchange rate is for.
  @ObservationIgnored private var rateCurrencies = ""
  /// Moves on with every check, so that an answer that comes late is dropped.
  @ObservationIgnored private var run = 0
  /// Until a check that a new date started has come to an end.
  @ObservationIgnored private var needsCheck = false
  @ObservationIgnored private let budget: any ReceiptBudgetProviding
  @ObservationIgnored private let locale: Locale

  init(
    title: String = "",
    amountText: String = "",
    occurredOn: Date = .now,
    notes: String = "",
    pillar: BudgetPillar = .fundamentals,
    categoryId: String? = nil,
    budget: any ReceiptBudgetProviding,
    locale: Locale = .current
  ) {
    self.title = title
    self.amountText = amountText
    self.notes = notes
    currentPillar = pillar
    currentCategoryId = categoryId
    currentDate = occurredOn
    start = Texts(title: title, amountText: amountText, notes: notes)
    startDate = occurredOn
    amountDate = occurredOn
    startPillar = pillar
    startCategoryId = categoryId
    written = start
    self.budget = budget
    self.locale = locale
  }

  /// A plan item was linked. It belongs to the pillar, so a scan leaves that alone.
  func keepPillar() {
    isPillarChosen = true
  }

  // MARK: - Scanning

  /// `pillars` and `categories` are what the form lists: a suggestion it cannot
  /// show is ignored. Without a category list it shows the suggestion's own name.
  func fill(from scan: ReceiptScan, pillars: [BudgetPillar], categories: [ExpenseCategoryResponse]?) async {
    pendingScan = PendingScan(scan: scan, pillars: pillars, categories: categories)
    isBudgetCurrencyChosen = false
    lockAmount()
    await check()
  }

  /// Finishes the check that a new date started. Does nothing without one.
  func checkBudget() async {
    guard needsCheck else { return }
    await check()
  }

  private func startCheck() {
    lockAmount()
    needsCheck = true
    budgetCheckID += 1
  }

  private func lockAmount() {
    run += 1
    amountState = .checking
    currencyNote = nil
    budgetAnswer = nil
    isAnswering = false
    didAnswerFail = false
  }

  /// Looks up the budget of the expense's month, then writes the scan that waits
  /// for it. A newer check takes over from one still running, with its scan.
  private func check() async {
    run += 1
    let run = run
    let fill = pendingScan.map { ReceiptFormFill($0.scan, budgetCurrency: nil, locale: locale) }
    let date = isDateChosen ? currentDate : fill?.occurredOn ?? currentDate
    let total = fill?.amountText ?? receiptTotal
    let isKnown = await lookUpEnteredCurrency(ifNoTotalIn: total, unlessIn: date)
    guard run == self.run else { return }
    let currency = typedCurrency ?? startCurrency(ifNoTotalIn: total)
      ?? MoneyFormatter.resolvedCode((fill?.metadata ?? receiptMetadata)?.currency)

    // Without any currency there is nothing to compare the budget with.
    let answer: BudgetAnswer? = !isKnown ? .unavailable : currency == nil ? nil : await lookUp(on: date, fresh: false)
    guard run == self.run else { return }
    // The form went away or shows the camera again, and calls again when it is back.
    guard !Task.isCancelled else { return }
    needsCheck = false
    if let pending = pendingScan, let fill {
      write(fill, of: pending)
      pendingScan = nil
    }
    settle(answer)
  }

  /// An amount typed in another month, or that the form was opened with, can be
  /// in another currency. The planner does not know it when that month has no
  /// budget. False when it could not be found out.
  private func lookUpEnteredCurrency(ifNoTotalIn total: String, unlessIn date: Date) async -> Bool {
    let isStart = isStartAmount(ifNoTotalIn: total)
    guard isAmountTyped || isStart, typedCurrency ?? startCurrency(ifNoTotalIn: total) == nil else { return true }
    let enteredOn = isStart ? startDate : amountDate
    let month = Self.month(of: enteredOn)
    guard month != Self.month(of: date) else { return true }
    guard case let .known(code) = await lookUp(on: enteredOn, fresh: false) else { return false }
    lookedUpCurrencies[month] = code
    return true
  }

  private func lookUp(on date: Date, fresh: Bool) async -> BudgetAnswer {
    do {
      return .known(MoneyFormatter.resolvedCode(try await budget.lookUpBudgetCurrency(on: date, fresh: fresh)))
    } catch {
      return .unavailable
    }
  }

  private func write(_ fill: ReceiptFormFill, of pending: PendingScan) {
    let isNamed = !Self.isBlank(fill.metadata.merchant ?? "")
    write(isNamed || Self.isBlank(start.title) ? fill.title : start.title, to: \.title, \.title)
    write(fill.notes ?? start.notes, to: \.notes, \.notes)
    if !isDateChosen { currentDate = fill.occurredOn }
    receiptMetadata = fill.metadata
    receiptTotal = fill.amountText
    writeSuggestion(fill, of: pending)
  }

  private func writeSuggestion(_ fill: ReceiptFormFill, of pending: PendingScan) {
    let suggested = fill.pillar.flatMap { pending.pillars.contains($0) ? $0 : nil }
    if !isPillarChosen {
      currentPillar = suggested ?? startPillar
      suggestionBasis = suggested == nil ? nil : pending.scan.suggestion?.basis
    }
    guard !isCategoryChosen else { return }
    if suggested == currentPillar, let id = fill.categoryId, let name = categoryName(id, fill, pending) {
      setCategory(id, name: name)
    } else {
      setCategory(currentPillar == startPillar && !isPillarChosen ? startCategoryId : nil)
    }
  }

  /// Nil for a category the form cannot show under the suggested pillar.
  private func categoryName(_ id: String, _ fill: ReceiptFormFill, _ pending: PendingScan) -> String? {
    guard let categories = pending.categories else {
      return fill.categoryName.flatMap { Self.isBlank($0) ? nil : $0 }
    }
    return categories.first { $0.id == id && ($0.pillar == nil || $0.pillar == fill.pillar) }?.name
  }

  private func setCategory(_ id: String?, name: String? = nil) {
    currentCategoryId = id
    categoryName = name
  }

  private func write(
    _ value: String,
    to field: ReferenceWritableKeyPath<ExpenseFormFields, String>,
    _ last: WritableKeyPath<Texts, String>
  ) {
    guard Self.isBlank(self[keyPath: field]) || self[keyPath: field] == written[keyPath: last] else { return }
    self[keyPath: field] = value
    written[keyPath: last] = value
  }

  // MARK: - The amount's currency

  private var isAmountTyped: Bool {
    !Self.isBlank(amountText) && amountText != written.amountText
  }

  /// An amount the user typed stays in the currency it was typed in, whatever the
  /// next receipt or the next month's budget is in. Typed before the first scan,
  /// that is the budget's of the month the form showed. Nil when unknown.
  private var typedCurrency: String? {
    isAmountTyped ? fieldCurrency
      ?? (isTypedAfterFailure ? budgetCurrency(on: amountDate) : enteredCurrency(on: amountDate)) : nil
  }

  /// The amount the form was opened with comes back when a receipt has no total.
  private func startCurrency(ifNoTotalIn total: String) -> String? {
    isStartAmount(ifNoTotalIn: total) ? enteredCurrency(on: startDate) : nil
  }

  private func isStartAmount(ifNoTotalIn total: String) -> Bool {
    total.isEmpty && !Self.isBlank(start.amountText) && !isAmountTyped
  }

  /// The currency of an amount entered under the budget of that month. In the
  /// month itself the budget has to be known, because the change may have been saved.
  private func enteredCurrency(on date: Date) -> String? {
    let month = Self.month(of: date)
    return budgetCurrency(on: date) ?? (month == Self.month(of: currentDate) ? nil : currenciesBeforeFailure[month])
  }

  private func budgetCurrency(on date: Date) -> String? {
    MoneyFormatter.resolvedCode(budget.knownBudgetCurrency(on: date)) ?? lookedUpCurrencies[Self.month(of: date)]
  }

  private var receiptCurrency: String? {
    MoneyFormatter.resolvedCode(receiptMetadata?.currency)
  }

  private func settle(_ answer: BudgetAnswer?, isDeclined: Bool = false) {
    let typed = typedCurrency
    budgetAnswer = answer
    currencyNote = nil
    didAnswerFail = false
    if answer == .unavailable {
      currencyNote = .unchecked(receiptCurrency)
      if let typed { return useForeignCurrency(typed) }
      write("", to: \.amountText, \.amountText)
      fieldCurrency = nil
      amountState = .budget
      return
    }
    guard case let .known(budgetCode)? = answer, typed != nil || receiptCurrency != nil else {
      return useBudgetCurrency(nil)
    }

    // Typed in this budget's currency, only the receipt can be foreign.
    let typedForeign = typed == budgetCode ? nil : typed
    switch ReceiptCurrencyCheck.resolve(receipt: typedForeign ?? receiptCurrency, budget: budgetCode) {
    case .same:
      useBudgetCurrency(budgetCode)
    case let .noBudget(code):
      currencyNote = receiptCurrency.map { .receipt($0) }
      useBudgetCurrency(code)
    // The question is about the receipt.
    case let .askBudgetCurrency(code) where !isDeclined && code == receiptCurrency:
      write("", to: \.amountText, \.amountText)
      amountState = .question(code)
    case let .askBudgetCurrency(code), let .foreign(code):
      // Before the first check, the receipt's own total was copied from it.
      let isCopied = fieldCurrency == nil && isReceiptTotal(amountText)
      if typedForeign == nil, isBudgetCurrencyChosen || (isAmountTyped && !isCopied) {
        // Typed in the budget's currency, so there is nothing to convert. What
        // the form wrote is not: another month can have brought it back.
        write("", to: \.amountText, \.amountText)
        currencyNote = .enterAmount(receipt: code, budget: budgetCode ?? "")
        fieldCurrency = budgetCode
        amountState = .budget
      } else {
        write(receiptTotal, to: \.amountText, \.amountText)
        useForeignCurrency(code)
      }
    }
  }

  /// Nothing to convert: the amount is in `currency`, the budget's or, without a
  /// budget, its own.
  private func useBudgetCurrency(_ currency: String?) {
    write(receiptTotal.isEmpty ? start.amountText : receiptTotal, to: \.amountText, \.amountText)
    let start = startCurrency(ifNoTotalIn: receiptTotal)
    if let start, budgetAnswer != .known(nil), start != budgetCurrency { return useForeignCurrency(start) }
    fieldCurrency = start ?? currency
    amountState = .budget
  }

  private func useForeignCurrency(_ code: String) {
    let currencies = "\(code) \(budgetCurrency ?? "")"
    if currencies != rateCurrencies { exchangeRateText = "" }
    rateCurrencies = currencies
    fieldCurrency = code
    amountState = .foreign(code)
  }

  /// The way back from an exchange rate: the user enters the amount in the
  /// budget's currency. Holds until the next receipt.
  func enterAmountInBudgetCurrency() {
    guard case .foreign = amountState else { return }
    isBudgetCurrencyChosen = true
    amountText = ""
    written.amountText = ""
    exchangeRateText = ""
    fieldCurrency = budgetCurrency
    amountState = .budget
    currencyNote = receiptCurrency.map { receipt in
      budgetCurrency.map { .enterAmount(receipt: receipt, budget: $0) } ?? .unchecked(receipt)
    }
  }

  private func isReceiptTotal(_ text: String) -> Bool {
    guard let number = MoneyInputParser.parse(text, locale: locale) else { return false }
    return MoneyInputParser.parse(receiptTotal, locale: locale) == number
  }

  // MARK: - "Is your budget in EUR?"

  /// Yes. A failure keeps the question open, with everything that was typed.
  func confirmBudgetCurrency() async {
    guard case let .question(code) = amountState, !isAnswering else { return }
    let run = run
    // Without a budget in this month another month's is changed.
    let before = [currentDate, amountDate, startDate].map { ($0, budgetCurrency(on: $0)) }
    lookedUpCurrencies = [:]
    isAnswering = true
    didAnswerFail = false
    do {
      let now = try await budget.changeBudgetCurrency(on: currentDate, to: code)
      guard run == self.run else { return }
      // The amount can be from a month whose budget has not changed.
      let isKnown = await lookUpEnteredCurrency(ifNoTotalIn: receiptTotal, unlessIn: currentDate)
      guard run == self.run else { return }
      isAnswering = false
      settle(isKnown ? .known(MoneyFormatter.resolvedCode(now)) : .unavailable)
    } catch {
      for case let (date, code?) in before where budgetCurrency(on: date) == nil {
        currenciesBeforeFailure[Self.month(of: date)] = code
        if Self.month(of: date) == Self.month(of: amountDate) { isTypedAfterFailure = false }
      }
      guard run == self.run else { return }
      isAnswering = false
      didAnswerFail = true
    }
  }

  /// No. After a Yes that failed the budget may be in the new currency already,
  /// so it is loaded again.
  func declineBudgetCurrency() async {
    guard case .question = amountState, !isAnswering else { return }
    guard didAnswerFail else { return settle(budgetAnswer, isDeclined: true) }
    let run = run
    isAnswering = true
    let answer = await lookUp(on: currentDate, fresh: true)
    guard run == self.run else { return }
    isAnswering = false
    settle(answer, isDeclined: true)
  }

  // MARK: - Helpers

  private static func month(of date: Date) -> DateComponents {
    Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
  }

  /// In `Decimal`, because 1.005 × 100 is 100.49999999999999 in `Double`.
  private static func cents(_ amount: Double, times rate: Double) -> Double? {
    guard let amount = Decimal(string: amount.description), let rate = Decimal(string: rate.description) else { return nil }
    var product = amount * rate
    var rounded = Decimal()
    NSDecimalRound(&rounded, &product, 2, .plain)
    // Not `NSDecimalNumber.doubleValue`: it makes 13.53 into 13.530000000000001.
    return rounded.isFinite ? Double(rounded.description) : nil
  }

  private static func isBlank(_ text: String) -> Bool {
    text.allSatisfy(\.isWhitespace)
  }
}
