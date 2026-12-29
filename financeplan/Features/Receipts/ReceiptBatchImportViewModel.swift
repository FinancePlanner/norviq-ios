import Factory
import Foundation
import PhotosUI
import StockPlanShared
import SwiftUI

/// One expense line awaiting confirmation.
///
/// Amounts are strings because the user is editing them: a half-typed "12."
/// is a valid intermediate state and an empty field must stay distinguishable
/// from zero. Parsing happens once, at commit. An amount is always in the
/// receipt's own currency, also after the user changed it.
struct ReceiptExpenseLine: Identifiable, Equatable {
  let id = UUID()
  var title: String
  var amount: String
  private(set) var pillar: BudgetPillar
  var categoryId: String?
  var isIncluded: Bool = true
  /// Stable identity for this line within its receipt, so re-scanning the same
  /// slip dedupes on the server instead of inserting a second copy.
  let externalId: String?

  init(
    title: String, amount: String, pillar: BudgetPillar, categoryId: String? = nil, isIncluded: Bool = true,
    externalId: String?
  ) {
    self.title = title
    self.amount = amount
    self.pillar = pillar
    self.categoryId = categoryId
    self.isIncluded = isIncluded
    self.externalId = externalId
  }

  /// Drops the category when it does not belong to the new pillar.
  mutating func setPillar(_ pillar: BudgetPillar, categories: [ExpenseCategoryResponse]) {
    self.pillar = pillar
    if !categories.fitting(pillar).contains(where: { $0.id == categoryId }) { categoryId = nil }
  }
}

extension [ExpenseCategoryResponse] {
  /// The categories of `pillar`, and those of no pillar.
  func fitting(_ pillar: BudgetPillar) -> [ExpenseCategoryResponse] {
    filter { $0.pillar == nil || $0.pillar == pillar }
  }
}

/// One scanned receipt and the expenses it produced.
struct ReceiptBatchEntry: Identifiable, Equatable {
  let id = UUID()
  var merchant: String
  var occurredOn: Date = .now
  /// The currency of every amount in `lines`. Nil when the receipt names none.
  var currency: String?
  var lines: [ReceiptExpenseLine]
  var metadata: ExpenseReceiptMetadata?
  /// What was bought, when the receipt became one expense.
  var notes: String?
  /// Where past receipts of this merchant went. Every line starts with it.
  var suggestion: ReceiptSuggestion?

  /// Set when the receipt listed items whose sum does not match its printed
  /// total. Both figures are shown rather than either being trusted.
  var reconciliationWarning: String?

  /// Set when the amounts need an exchange rate to `budgetCurrency`. The model
  /// keeps both up to date with the budget of the date's month.
  var foreignCurrency: String?
  var budgetCurrency: String?
  /// How much one unit of `foreignCurrency` is in `budgetCurrency`.
  var exchangeRateText = ""

  /// True when the receipt was read as a single expense, so that an itemised
  /// split isn't silently expected.
  var isSingleLine: Bool { lines.count == 1 }

  var hasIncludedLines: Bool { lines.contains(where: \.isIncluded) }
}

/// The server's part of scanning several receipts.
@MainActor
protocol ReceiptBatchServicing: Sendable {
  func scanBatch(_ images: [ScreenshotUploadImage]) async throws -> ReceiptBatchScanResponse
  func commitReceipts(_ payload: ReceiptImportCommitRequest) async throws -> ReceiptImportCommitResponse
}

extension ReceiptsHTTPClient: ReceiptBatchServicing {}

@MainActor
@Observable
final class ReceiptBatchImportViewModel {
  nonisolated deinit {}

  static let maxImages = ReceiptsHTTPClient.maxBatchImages

  /// What a receipt's currency means for its amounts.
  enum CurrencyState: Equatable {
    /// The amounts are saved as they are.
    case asIs
    /// The month's budget is being looked up.
    case checking
    /// The month's budget could not be looked up. Adding the expenses tries again.
    case unchecked
    /// "Is your budget in EUR?", asked once for all receipts.
    case question(String)
    /// The amounts need an exchange rate.
    case foreign(String)
  }

  var pickedItems: [PhotosPickerItem] = [] {
    didSet { handlePicked(oldValue: oldValue) }
  }

  var entries: [ReceiptBatchEntry] = []
  private(set) var warnings: [String] = []
  private(set) var errorMessage: String?
  private(set) var isScanning = false
  private(set) var isCommitting = false
  private(set) var didCommit = false
  private(set) var importedCount = 0
  private(set) var skippedCount = 0

  /// The answer to `question` is being saved or checked.
  private(set) var isAnswering = false
  /// The budgets that a Yes changed before it failed for another month.
  private(set) var changedMonths: [Date] = []

  let pillars: [BudgetPillar]
  let categories: [ExpenseCategoryResponse]

  private enum BudgetAnswer: Equatable {
    /// Nil when the month has no budget.
    case known(String?)
    case unavailable
  }

  /// By month. A month that is missing was not looked up yet.
  private var budgets: [DateComponents: BudgetAnswer] = [:]
  /// Months in which a Yes failed. It may have been saved even so.
  private var uncertainMonths: Set<DateComponents> = []
  /// The currencies that the user said the budget is not in.
  private var declinedCurrencies: Set<String> = []
  private var failedCurrency: String?

  @ObservationIgnored private let client: any ReceiptBatchServicing
  @ObservationIgnored private let budget: any ReceiptBudgetProviding
  @ObservationIgnored private let locale: Locale
  @ObservationIgnored private let timeZone: TimeZone
  @ObservationIgnored private let now: () -> Date

  /// `pillars` and `categories` are what the sheet lists: a suggestion it cannot
  /// show is ignored.
  init(
    client: any ReceiptBatchServicing = Container.shared.receiptsHTTPClient(),
    budget: any ReceiptBudgetProviding,
    pillars: [BudgetPillar] = BudgetPillar.allCases,
    categories: [ExpenseCategoryResponse] = [],
    locale: Locale = .current,
    timeZone: TimeZone = .current,
    now: @escaping () -> Date = { .now }
  ) {
    self.client = client
    self.budget = budget
    self.pillars = pillars
    self.categories = categories
    self.locale = locale
    self.timeZone = timeZone
    self.now = now
  }

  var selectedLineCount: Int {
    entries.reduce(0) { $0 + $1.lines.filter(\.isIncluded).count }
  }

  var commitSummary: String {
    var parts = [String(localized: "Added \(importedCount) expenses.")]
    if skippedCount > 0 {
      parts.append(String(localized: "\(skippedCount) were already recorded and skipped."))
    }
    return parts.joined(separator: " ")
  }

  // MARK: - Scanning

  private func handlePicked(oldValue: [PhotosPickerItem]) {
    guard pickedItems != oldValue, !pickedItems.isEmpty else { return }
    Task { await scanPicked(pickedItems) }
  }

  private func scanPicked(_ items: [PhotosPickerItem]) async {
    isScanning = true
    var photos: [Data] = []
    var unreadable = 0
    for item in items.prefix(Self.maxImages) {
      if let data = try? await item.loadTransferable(type: Data.self) {
        photos.append(data)
      } else {
        unreadable += 1
      }
    }
    await scanPhotos(photos, unreadable: unreadable)
    // So that the same photos can be chosen again.
    pickedItems = []
  }

  /// Scans pages from the document camera, one receipt each, and adds them to
  /// what is already here.
  func scanCaptured(_ pages: [Data]) async {
    guard !isScanning else { return }
    let free = max(0, Self.maxImages - entries.count)
    guard free > 0 else {
      errorMessage = String(localized: "You can scan up to \(Self.maxImages) receipts at a time.")
      return
    }
    if pages.count > free {
      warnings.append(String(localized: "\(pages.count - free) pages were left out. Scan them after you add these receipts."))
    }
    await scanPhotos(Array(pages.prefix(free)), unreadable: 0)
  }

  private func scanPhotos(_ photos: [Data], unreadable: Int) async {
    isScanning = true
    let images = await Self.prepared(photos)
    await scan(images, unreadable: unreadable + photos.count - images.count)
  }

  /// Decoding and re-encoding photos is slow, so it stays off the main actor.
  @concurrent
  private nonisolated static func prepared(_ photos: [Data]) async -> [ScreenshotUploadImage] {
    photos.compactMap { UploadImagePreparer.prepare($0) }
  }

  func cameraFailed() {
    errorMessage = String(localized: "The camera can’t be used. Allow it in Settings, or choose photos.")
  }

  /// `unreadable` is how many photos were dropped before this.
  func scan(_ images: [ScreenshotUploadImage], unreadable: Int = 0) async {
    isScanning = true
    errorMessage = nil
    defer { isScanning = false }
    guard !images.isEmpty else {
      errorMessage = String(localized: "None of those photos could be read.")
      return
    }

    do {
      let response = try await client.scanBatch(images)
      var unreadable = unreadable
      for result in response.results {
        guard let draft = result.draft, result.recognized else {
          unreadable += 1
          continue
        }
        entries.append(makeEntry(from: ReceiptScan(draft: draft, suggestion: result.suggestion)))
      }
      if entries.isEmpty {
        errorMessage = String(localized: "None of those photos could be read.")
      } else if unreadable > 0 {
        warnings.append(String(localized: "\(unreadable) photos could not be read and were skipped."))
      }
    } catch where AIConsentRequired.matches(error) {
      errorMessage = String(localized: "Reading receipt photos needs your permission to use AI. Allow it, then try again.")
    } catch {
      errorMessage = (error as? any LocalizedError)?.errorDescription
        ?? String(localized: "Could not read those receipts. Try again, or enter the expense manually.")
    }
  }

  /// Turns a receipt into editable lines.
  ///
  /// Line items become one expense each, but only when they reconcile with the
  /// printed total. When they don't, OCR misread at least one figure, and
  /// splitting on numbers we know are wrong would quietly corrupt the month,
  /// so the receipt falls back to a single expense for the total and says why.
  private func makeEntry(from scan: ReceiptScan) -> ReceiptBatchEntry {
    let draft = scan.draft
    let fill = ReceiptFormFill(scan, budgetCurrency: nil, locale: locale, timeZone: timeZone, now: now())
    let suggestion = scan.suggestion.flatMap { pillars.contains($0.pillar) ? $0 : nil }
    let pillar = suggestion?.pillar ?? .fundamentals
    let categoryId = categories.fitting(pillar).first { $0.id == suggestion?.categoryId }?.id
    let identity = Self.identity(for: draft)

    var entry = ReceiptBatchEntry(
      merchant: fill.title,
      occurredOn: fill.occurredOn,
      currency: draft.currency,
      lines: [],
      metadata: fill.metadata,
      suggestion: suggestion
    )
    if draft.lineItemsReconcile == true {
      entry.lines = draft.lineItems.enumerated().map { index, item in
        ReceiptExpenseLine(
          title: item.description,
          amount: Self.format(item.amount, locale: locale),
          pillar: pillar,
          categoryId: categoryId,
          externalId: identity.map { "\($0)#\(index)" }
        )
      }
      return entry
    }

    entry.lines = [
      ReceiptExpenseLine(
        title: fill.title, amount: fill.amountText, pillar: pillar, categoryId: categoryId, externalId: identity
      )
    ]
    entry.notes = fill.notes
    if draft.lineItemsReconcile == false, let sum = draft.lineItemsSum, let total = draft.total {
      let items = MoneyFormatter.string(sum, currencyCode: draft.currency)
      let printed = MoneyFormatter.string(total, currencyCode: draft.currency)
      entry.reconciliationWarning = String(
        localized: "The items add up to \(items), but the receipt says \(printed), so they were not split. Check the total."
      )
    }
    return entry
  }

  /// What the server recognises a receipt by when it is scanned again: the
  /// seller, the printed date and the printed total. The seller is the tax ID,
  /// or else the name. Nil without either: the server then compares the date, the
  /// amount and the title.
  static func identity(for draft: ReceiptDraft) -> String? {
    let merchant = draft.merchant?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let seller = draft.taxId?.nilIfBlank ?? merchant?.nilIfBlank else { return nil }
    return [seller, draft.date ?? "", draft.total.map { String($0) } ?? ""].joined(separator: "|")
  }

  // MARK: - Currency

  /// The months whose budgets the receipts are compared with. When it changes,
  /// the sheet calls `checkBudgets()`.
  var budgetMonths: Set<DateComponents> {
    Set(comparedEntries.map { month(of: $0.occurredOn) })
  }

  /// Without a currency, or with nothing to add, there is nothing to compare.
  private var comparedEntries: [ReceiptBatchEntry] {
    entries.filter { $0.hasIncludedLines && MoneyFormatter.resolvedCode($0.currency) != nil }
  }

  func currencyState(of entry: ReceiptBatchEntry) -> CurrencyState {
    guard entry.hasIncludedLines, MoneyFormatter.resolvedCode(entry.currency) != nil else { return .asIs }
    switch budgets[month(of: entry.occurredOn)] {
    case nil: return .checking
    case .unavailable: return .unchecked
    case let .known(budget): return compare(entry, with: budget)
    }
  }

  private func compare(_ entry: ReceiptBatchEntry, with budget: String?) -> CurrencyState {
    switch ReceiptCurrencyCheck.resolve(receipt: entry.currency, budget: budget) {
    case .same, .noBudget: .asIs
    case let .askBudgetCurrency(code) where !declinedCurrencies.contains(code): .question(code)
    case let .askBudgetCurrency(code), let .foreign(code): .foreign(code)
    }
  }

  /// Looks up the budgets that are not known yet.
  func checkBudgets() async {
    await lookUpBudgets(again: false)
    settle()
  }

  /// With `again`, also those that could not be looked up, or that may have
  /// changed.
  private func lookUpBudgets(again: Bool) async {
    for entry in comparedEntries {
      let month = month(of: entry.occurredOn)
      let isUncertain = uncertainMonths.contains(month)
      switch budgets[month] {
      case nil: break
      case .unavailable: if !again { continue }
      case .known: if !again || !isUncertain { continue }
      }
      let answer = await lookUp(entry.occurredOn, fresh: isUncertain)
      // The sheet went away, or another check has taken over.
      guard !Task.isCancelled else { return }
      // A later lookup, or a Yes, has answered already.
      if !isUncertain, case .known = budgets[month] { continue }
      budgets[month] = answer
      if answer != .unavailable { uncertainMonths.remove(month) }
    }
  }

  private func lookUp(_ date: Date, fresh: Bool) async -> BudgetAnswer {
    do {
      return .known(MoneyFormatter.resolvedCode(try await budget.lookUpBudgetCurrency(on: date, fresh: fresh)))
    } catch {
      return .unavailable
    }
  }

  /// Writes what the budgets mean into the receipts. A rate between two other
  /// currencies is dropped.
  private func settle() {
    for index in entries.indices {
      let entry = entries[index]
      guard case let .known(budget)? = budgets[month(of: entry.occurredOn)] else { continue }
      var foreign: String?
      if case let .foreign(code) = compare(entry, with: budget) { foreign = code }
      guard foreign != entry.foreignCurrency || budget != entry.budgetCurrency else { continue }
      entries[index].foreignCurrency = foreign
      entries[index].budgetCurrency = budget
      entries[index].exchangeRateText = ""
    }
  }

  // MARK: - "Is your budget in EUR?"

  /// The currency of the open question. Two can follow each other, never at once.
  /// Nil while a budget is being looked up, so that one answer is for all months.
  var question: String? {
    let states = entries.map(currencyState)
    guard !states.contains(.checking) else { return nil }
    return states.lazy.compactMap { state in
      if case let .question(code) = state { code } else { nil }
    }.first
  }

  /// The question is still open because a Yes failed.
  var didAnswerFail: Bool {
    failedCurrency != nil && failedCurrency == question
  }

  /// One date in every month that the question is about.
  var questionMonths: [Date] {
    guard let question else { return [] }
    var months: Set<DateComponents> = []
    return entries
      .filter { currencyState(of: $0) == .question(question) && months.insert(month(of: $0.occurredOn)).inserted }
      .map(\.occurredOn)
  }

  /// Yes. A failure keeps the question open for the months not changed yet, and
  /// `changedMonths` has those that were.
  func confirmBudgetCurrency() async {
    guard let code = question, !isAnswering, !isCommitting else { return }
    isAnswering = true
    defer { isAnswering = false }
    if failedCurrency != code { changedMonths = [] }
    failedCurrency = nil

    for date in questionMonths {
      let month = month(of: date)
      do {
        let now = MoneyFormatter.resolvedCode(try await budget.changeBudgetCurrency(on: date, to: code))
        budgets[month] = .known(now)
        uncertainMonths.remove(month)
        if now == code { changedMonths.append(date) }
      } catch {
        uncertainMonths.insert(month)
        failedCurrency = code
        break
      }
    }
    if failedCurrency == nil { changedMonths = [] }
    settle()
  }

  /// No. After a Yes that failed the budget may be in the new currency already,
  /// so it is looked up again.
  func declineBudgetCurrency() async {
    guard let code = question, !isAnswering, !isCommitting else { return }
    isAnswering = true
    defer { isAnswering = false }
    if failedCurrency == code { await lookUpBudgets(again: true) }
    failedCurrency = nil
    changedMonths = []
    declinedCurrencies.insert(code)
    settle()
  }

  // MARK: - Amounts

  /// What a line is saved with, or nil when it cannot be saved yet.
  private func savedAmount(of line: ReceiptExpenseLine, in entry: ReceiptBatchEntry) -> ExpenseFormFields.SavedAmount? {
    guard let amount = Self.parse(line.amount, locale: locale), amount > 0 else { return nil }
    guard let code = entry.foreignCurrency else { return .init(amount: amount) }
    guard let rate = rate(of: entry), let converted = ReceiptCurrencyCheck.converted(amount, at: rate), converted > 0 else {
      return nil
    }
    return .init(amount: converted, foreignAmount: amount, foreignCurrency: code, exchangeRate: rate)
  }

  private func rate(of entry: ReceiptBatchEntry) -> Double? {
    MoneyInputParser.parseRate(entry.exchangeRateText, locale: locale).flatMap { $0 > 0 ? $0 : nil }
  }

  /// The selected lines in the receipt's currency.
  func includedTotal(of entry: ReceiptBatchEntry) -> Double {
    entry.lines.filter(\.isIncluded).compactMap { Self.parse($0.amount, locale: locale) }.reduce(0, +)
  }

  /// The selected lines in the budget's currency. Nil until all can be converted.
  func convertedTotal(of entry: ReceiptBatchEntry) -> Double? {
    guard case .foreign = currencyState(of: entry) else { return nil }
    let amounts = entry.lines.filter(\.isIncluded).map { savedAmount(of: $0, in: entry)?.amount }
    guard !amounts.contains(nil) else { return nil }
    return ReceiptCurrencyCheck.converted(amounts.compactMap(\.self).reduce(0, +), at: 1)
  }

  // MARK: - Adding

  func commit() async {
    guard !isCommitting, !isScanning, !isAnswering else { return }
    isCommitting = true
    errorMessage = nil
    defer { isCommitting = false }

    await lookUpBudgets(again: true)
    settle()
    guard let items = makeItems() else { return }

    do {
      let response = try await client.commitReceipts(ReceiptImportCommitRequest(items: items))
      importedCount = response.imported
      skippedCount = response.skipped
      warnings = response.errors.map(\.message)
      didCommit = true
    } catch {
      errorMessage = (error as? any LocalizedError)?.errorDescription
        ?? String(localized: "Could not add those expenses. Try again.")
    }
  }

  /// All or nothing: nil, with the reason in `errorMessage`, while a selected
  /// line cannot be saved.
  private func makeItems() -> [ReceiptImportItem]? {
    var items: [ReceiptImportItem] = []
    for entry in entries where entry.hasIncludedLines {
      if let problem = currencyProblem(of: entry) {
        errorMessage = problem
        return nil
      }
      for line in entry.lines where line.isIncluded {
        guard let saved = savedAmount(of: line, in: entry), let title = line.title.nilIfBlank else {
          errorMessage = String(localized: "Give every selected expense a title and an amount above 0, or deselect it.")
          return nil
        }
        items.append(
          ReceiptImportItem(
            externalId: line.externalId,
            expense: ExpenseRequest(
              title: title.trimmingCharacters(in: .whitespaces),
              amount: saved.amount,
              pillar: line.pillar,
              occurredOn: dayText(entry.occurredOn),
              categoryId: line.categoryId,
              foreignAmount: saved.foreignAmount,
              foreignCurrency: saved.foreignCurrency,
              exchangeRate: saved.exchangeRate,
              notes: entry.notes,
              receiptMetadata: entry.metadata
            )
          )
        )
      }
    }
    guard !items.isEmpty else {
      errorMessage = String(localized: "Select at least one expense to add.")
      return nil
    }
    return items
  }

  private func currencyProblem(of entry: ReceiptBatchEntry) -> String? {
    switch currencyState(of: entry) {
    case .asIs: nil
    case .checking, .unchecked:
      String(localized: "Couldn’t check your budget’s currency, so nothing was added. Try again.")
    case .question:
      String(localized: "First answer the question about your budget’s currency.")
    case .foreign:
      rate(of: entry) == nil ? String(localized: "Enter an exchange rate for every receipt in another currency.") : nil
    }
  }

  static func parse(_ raw: String, locale: Locale = .current) -> Double? {
    MoneyInputParser.parseSigned(raw, locale: locale)
  }

  static func format(_ value: Double, locale: Locale = .current) -> String {
    MoneyInputParser.text(for: value, locale: locale)
  }

  // MARK: - Dates

  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  private func month(of date: Date) -> DateComponents {
    calendar.dateComponents([.year, .month], from: date)
  }

  /// The day that the date field shows, as `yyyy-MM-dd`.
  private func dayText(_ date: Date) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}

private extension String {
  var nilIfBlank: String? {
    trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
  }
}
