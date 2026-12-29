import Foundation
import Observation
import StockPlanShared

/// A month's budget as "Adjust monthly budget" shows it, to be compared with the
/// server's before a save.
nonisolated struct ShownBudget: Equatable {
  /// Nil for a month without a budget of its own.
  let id: String?
  /// For such a month the one a new budget gets: the latest budget's, or USD.
  let currency: String
  let netSalary: Double
}

nonisolated enum NetSalaryUpdate: Equatable {
  case saved
  /// Nothing was saved. This is what the server has now.
  case changedElsewhere(ShownBudget)
}

nonisolated enum NetSalaryUpdateError: Error, Equatable {
  /// The month's budget could not be looked up, so nothing was sent.
  case lookupFailed
  case notSaved
}

/// Where the sheet gets its budget from and saves it to. The planner's view model.
@MainActor
protocol MonthlyBudgetStore: AnyObject {
  /// Nil when the planner does not know the month's currency for certain.
  func shownBudget(on month: Date) -> ShownBudget?
  /// The same, fresh from the server.
  func lookUpShownBudget(on month: Date) async throws -> ShownBudget
  /// `currency` is nil when the user did not change it. Throws `NetSalaryUpdateError`.
  func updateNetSalary(
    _ amount: Double, currency: String?, on month: Date, replacing shown: ShownBudget
  ) async throws -> NetSalaryUpdate
}

@MainActor
extension ShownBudget {
  /// `budget` is what `MonthBudget.snapshot(on:)` gave: the month's own, or the latest.
  init(_ budget: BudgetSnapshotResponse?, on month: Date) {
    let own = budget.flatMap { MonthBudget.isOwn($0, on: month) ? $0 : nil }
    self.init(
      id: own?.id.lowercased(),
      currency: MoneyFormatter.resolvedCode(budget?.currencyCode) ?? "USD",
      netSalary: own?.netSalary ?? 0
    )
  }
}

extension ExpensesServicing {
  /// Changes the month's own budget, or makes one from the latest. `budget` is
  /// what `MonthBudget.snapshot(on:)` gave, and has to be fresh: a `POST` replaces
  /// a budget the month already has, and both empty shares they are not sent.
  func saveBudget(
    _ netSalary: Double, shares: [String: Double]? = nil, currency: String?, on month: Date, over budget: BudgetSnapshotResponse?
  ) async throws -> BudgetSnapshotResponse {
    if let budget, MonthBudget.isOwn(budget, on: month) {
      return try await updateSnapshot(
        snapshotId: budget.id,
        payload: BudgetSnapshotRequest(
          monthStart: budget.monthStart, netSalary: netSalary, targetShares: shares ?? budget.targetShares, currencyCode: currency
        )
      )
    }
    let defaults = Dictionary(uniqueKeysWithValues: BudgetPillar.defaultShares.map { ($0.key.rawValue, $0.value) })
    return try await createBudgetSnapshot(
      request: BudgetSnapshotRequest(
        monthStart: MonthBudget.monthStart(of: month),
        netSalary: netSalary,
        targetShares: shares ?? budget?.targetShares ?? defaults,
        currencyCode: currency
      )
    )
  }
}

/// A row of the currency list.
nonisolated struct CurrencyOption: Equatable, Identifiable {
  let code: String
  let name: String

  var id: String { code }

  /// `first`, EUR, USD, GBP and BRL, then the rest by name.
  static func list(startingWith first: [String?], locale: Locale) -> [CurrencyOption] {
    var listed: Set<String> = []
    let top = (first.compactMap(MoneyFormatter.resolvedCode) + ["EUR", "USD", "GBP", "BRL"])
      .filter { listed.insert($0).inserted }
    let rest = Locale.commonISOCurrencyCodes
      .filter { listed.insert($0).inserted }
      .map { CurrencyOption(code: $0, locale: locale) }
      .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedAscending }
    return top.map { CurrencyOption(code: $0, locale: locale) } + rest
  }
}

nonisolated extension CurrencyOption {
  /// "Euro (EUR)", or the code alone when the currency has no name.
  init(code: String, locale: Locale) {
    let name = locale.localizedString(forCurrencyCode: code)
    self.init(code: code, name: name.flatMap { $0 == code ? nil : "\($0) (\(code))" } ?? code)
  }
}

/// The amount and currency in "Adjust monthly budget", and their save.
@MainActor
@Observable
final class MonthlyBudgetEditor {
  nonisolated deinit {}

  enum Problem: Equatable {
    case unreadableAmount
    case lookupFailed
    case changedElsewhere
    case notSaved

    /// What a failed save of a budget says.
    init(_ error: any Error) {
      self = error as? NetSalaryUpdateError == .lookupFailed ? .lookupFailed : .notSaved
    }

    var message: String {
      switch self {
      case .unreadableAmount:
        String(localized: "Enter a valid amount, like 2500 or 2500.50.")
      case .lookupFailed:
        String(localized: "Couldn’t check this month’s budget, so nothing was saved. Try again.")
      case .changedElsewhere:
        String(localized: "This month’s budget was changed elsewhere. Check the amount and the currency, then save again.")
      case .notSaved:
        String(localized: "Couldn’t save your monthly budget. Try again.")
      }
    }
  }

  /// The month on screen when the sheet opened. The planner can move on.
  let month: Date
  var amountText: String {
    didSet { if amountText != oldValue { problem = nil } }
  }
  /// The choice. Empty while no budget is known.
  var currency = "" {
    didSet { if currency != oldValue { problem = nil } }
  }
  private(set) var isSaving = false
  /// The sheet closes. Stays true, so that nothing is saved twice.
  private(set) var isSaved = false
  /// Why the last save did nothing. Gone with the next change.
  private(set) var problem: Problem?
  private(set) var didLoadFail = false

  private var shown: ShownBudget?
  @ObservationIgnored private let store: any MonthlyBudgetStore
  @ObservationIgnored private let locale: Locale
  /// What the sheet put in the amount field, until the user made it their own.
  @ObservationIgnored private var filledText: String?
  /// The last save may have been stored all the same.
  @ObservationIgnored private var isAnswerLost = false

  init(month: Date, store: any MonthlyBudgetStore, locale: Locale = .current) {
    self.month = month
    self.store = store
    self.locale = locale
    let known = store.shownBudget(on: month)
    let text = Self.amountText(for: known?.netSalary ?? 0, locale: locale)
    filledText = text
    amountText = text
    if let known { show(known) }
  }

  static func amountText(for value: Double, locale: Locale = .current) -> String {
    MoneyInputParser.text(for: value, locale: locale)
  }

  var isLoaded: Bool { shown != nil }

  var isCurrencyChanged: Bool {
    shown.map { $0.currency != currency } ?? false
  }

  var canSave: Bool { isLoaded && !isSaving && !isSaved }

  var currencyOptions: [CurrencyOption] {
    guard let shown else { return [] }
    return CurrencyOption.list(
      startingWith: [shown.currency, Locale.current.currency?.identifier], locale: MoneyFormatter.defaultLocale
    )
  }

  /// Looks the budget up when the planner does not know it.
  func load() async {
    guard shown == nil else { return }
    didLoadFail = false
    do {
      let budget = try await store.lookUpShownBudget(on: month)
      guard shown == nil else { return }
      show(budget)
    } catch {
      didLoadFail = true
    }
  }

  func save() async {
    guard canSave, let shown else { return }
    guard let amount = MoneyInputParser.parse(amountText, locale: locale) else {
      problem = .unreadableAmount
      return
    }
    isSaving = true
    defer { isSaving = false }
    problem = nil
    do {
      let update = try await store.updateNetSalary(
        amount, currency: isCurrencyChanged ? currency : nil, on: month, replacing: shown
      )
      switch update {
      case .saved:
        isSaved = true
      case let .changedElsewhere(budget)
        where isAnswerLost && budget.id != nil && budget.netSalary == amount && budget.currency == currency:
        // Not elsewhere, but by the save whose answer was lost.
        isSaved = true
      case let .changedElsewhere(budget):
        isAnswerLost = false
        let choice = isCurrencyChanged ? currency : nil
        show(budget)
        if let choice { currency = choice }
        problem = .changedElsewhere
      }
    } catch {
      problem = Problem(error)
      if problem == .notSaved { isAnswerLost = true }
    }
  }

  /// An amount the user did not change follows the budget.
  private func show(_ budget: ShownBudget) {
    shown = budget
    currency = budget.currency
    if isAmountChanged {
      filledText = nil
    } else {
      let text = Self.amountText(for: budget.netSalary, locale: locale)
      filledText = text
      amountText = text
    }
  }

  /// Written another way it is still the same amount.
  private var isAmountChanged: Bool {
    guard let filledText else { return true }
    return amountText != filledText
      && MoneyInputParser.parse(amountText, locale: locale) != MoneyInputParser.parse(filledText, locale: locale)
  }
}
