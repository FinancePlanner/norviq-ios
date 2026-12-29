import Foundation
import StockPlanShared

/// A scanned receipt as the values of an expense form.
struct ReceiptFormFill: Equatable {
  var title: String
  /// The total in the receipt's currency; empty when there is none.
  var amountText: String
  var occurredOn: Date
  /// One line per purchased item, such as "2 × Milk 1.98". Nil without items.
  var notes: String?
  var pillar: BudgetPillar?
  var categoryId: String?
  var categoryName: String?
  /// Set only when it differs from the budget's currency.
  var foreignCurrency: String?
  var metadata: ExpenseReceiptMetadata

  init(
    _ scan: ReceiptScan, budgetCurrency: String?, locale: Locale, timeZone: TimeZone = .current, now: Date = .now
  ) {
    let draft = scan.draft
    title = Self.nonBlank(draft.merchant) ?? Self.unnamedTitle(taxId: Self.nonBlank(draft.taxId), locale: locale)
    // Two decimals, because the field cuts a third one off. It also drops the minus
    // of a refund, which would then be saved as spending.
    let total = ((draft.total ?? 0) * 100).rounded() / 100
    amountText = total > 0 ? MoneyInputParser.text(for: total, locale: locale) : ""
    occurredOn = draft.date.flatMap { Self.date($0, in: timeZone) } ?? now
    notes = Self.notes(for: draft.lineItems, locale: locale)
    pillar = scan.suggestion?.pillar
    categoryId = scan.suggestion?.categoryId
    categoryName = scan.suggestion?.categoryName
    switch ReceiptCurrencyCheck.resolve(receipt: draft.currency, budget: budgetCurrency) {
    case let .askBudgetCurrency(code), let .foreign(code): foreignCurrency = code
    case .same, .noBudget: foreignCurrency = nil
    }
    // Never `rawPayload`: the QR text can hold the buyer's tax number.
    metadata = ExpenseReceiptMetadata(
      source: ExpenseReceiptSource(rawValue: draft.source.rawValue) ?? .qr,
      merchant: draft.merchant,
      taxIdentifier: draft.taxId,
      issuedOn: draft.date,
      currency: draft.currency,
      total: draft.total,
      vatTotal: draft.taxTotal
    )
  }

  /// A fiscal QR code has the seller's tax number, but not the name.
  private static func unnamedTitle(taxId: String?, locale: Locale) -> String {
    let receipt = String(localized: LocalizedStringResource("Receipt", locale: locale))
    return taxId.map { "\(receipt) · \($0)" } ?? receipt
  }

  /// `yyyy-MM-dd` at noon in `timeZone`, the zone in which the day is saved.
  private static func date(_ text: String, in timeZone: TimeZone) -> Date? {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
    guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let components = DateComponents(calendar: calendar, year: year, month: month, day: day, hour: 12)
    return components.isValidDate ? components.date : nil
  }

  /// The web app writes the same lines.
  private static func notes(for items: [ReceiptLineItem], locale: Locale) -> String? {
    guard !items.isEmpty else { return nil }
    let money = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2)).grouping(.never).locale(locale)
    return items.map { item in
      let times = item.quantity.flatMap { $0 == 1 ? nil : "\(MoneyInputParser.text(for: $0, locale: locale)) × " } ?? ""
      let name = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
      return "\(times)\(name) \(item.amount.formatted(money))"
    }
    .joined(separator: "\n")
  }

  private static func nonBlank(_ text: String?) -> String? {
    guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    return text
  }
}
