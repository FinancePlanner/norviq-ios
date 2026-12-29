import Foundation

/// What a receipt's currency means for the amount. An expense has no currency of
/// its own: its amount is in the currency of the month's budget.
nonisolated enum ReceiptCurrencyCheck: Equatable {
  /// The total can be saved as it is.
  case same
  /// USD is what the backend stores for a budget made without a currency, so it
  /// may not be what the user budgets in: ask before treating the receipt as foreign.
  case askBudgetCurrency(String)
  /// The total needs an exchange rate.
  case foreign(String)
  /// There is nothing to compare the receipt with.
  case noBudget(String)

  /// `budget` is nil when the user has none at all. A budget that could not be
  /// loaded is not a nil budget, and must not come here.
  static func resolve(receipt: String?, budget: String?) -> ReceiptCurrencyCheck {
    guard let receipt = MoneyFormatter.resolvedCode(receipt) else { return .same }
    guard let budget = MoneyFormatter.resolvedCode(budget) else { return .noBudget(receipt) }
    if receipt == budget { return .same }
    let isCode = receipt.wholeMatch(of: /[A-Z]{3}/) != nil
    return budget == "USD" && isCode ? .askBudgetCurrency(receipt) : .foreign(receipt)
  }

  /// An amount in the budget's currency, in cents: `rate` is how much one unit of
  /// the receipt's currency is in it. In `Decimal`, because 1.005 × 100 is
  /// 100.49999999999999 in `Double`.
  static func converted(_ amount: Double, at rate: Double) -> Double? {
    guard let amount = Decimal(string: amount.description), let rate = Decimal(string: rate.description) else { return nil }
    var product = amount * rate
    var rounded = Decimal()
    NSDecimalRound(&rounded, &product, 2, .plain)
    // Not `NSDecimalNumber.doubleValue`: it makes 13.53 into 13.530000000000001.
    return rounded.isFinite ? Double(rounded.description) : nil
  }
}
