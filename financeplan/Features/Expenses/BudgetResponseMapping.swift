import Foundation
import StockPlanShared

extension BudgetActivity {
  /// Nil when the server's id or day cannot be read.
  init?(_ expense: ExpenseResponse, calendar: Calendar = Calendar(identifier: .gregorian)) {
    guard let id = UUID(uuidString: expense.id),
      let occurredOn = BudgetDay.date(expense.occurredOn, calendar: calendar)
    else { return nil }
    self.init(
      id: id,
      title: expense.title,
      amount: expense.amount,
      pillar: expense.pillar,
      occurredOn: occurredOn,
      linkedPlanItemID: expense.linkedPlanItemId.flatMap(UUID.init(uuidString:)),
      categoryId: expense.categoryId,
      splitMode: expense.splitMode,
      userSharePercent: expense.userSharePercent,
      foreignAmount: expense.foreignAmount,
      foreignCurrency: expense.foreignCurrency,
      exchangeRate: expense.exchangeRate,
      notes: expense.notes,
      receiptMetadata: expense.receiptMetadata
    )
  }
}

extension BudgetPlanItem {
  init?(_ item: BudgetPlanItemResponse, categoryName: String? = nil) {
    guard let id = UUID(uuidString: item.id) else { return nil }
    self.init(
      id: id,
      title: item.title,
      plannedAmount: item.plannedAmount,
      pillar: item.pillar,
      categoryId: item.categoryId,
      categoryName: categoryName,
      splitMode: item.splitMode,
      userSharePercent: item.userSharePercent,
      targetType: item.targetType,
      incomePercentage: item.incomePercentage,
      thresholdOverride: item.thresholdOverride,
      allocationKind: item.allocationKind,
      reallocationEligible: item.reallocationEligible,
      destinationFinancialGoalId: item.destinationFinancialGoalId,
      destinationPortfolioListId: item.destinationPortfolioListId
    )
  }
}

/// Days as the server writes them, `yyyy-MM-dd`, at midnight in the time zone
/// of `calendar`.
///
/// A calendar keeps the time zone it was made in. Whoever compares these dates
/// with a kept calendar must pass that one: another zone's midnight can be the
/// day before.
enum BudgetDay {
  static func date(_ day: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
    let parts = day.split(separator: "-")
    guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
      return nil
    }
    return calendar.date(from: DateComponents(year: year, month: month, day: day))
  }

  /// The first and last day of the month that `day` is in.
  static func month(of day: String) -> (first: String, last: String)? {
    let calendar = Calendar(identifier: .gregorian)
    guard let date = date(day, calendar: calendar),
      let length = calendar.range(of: .day, in: .month, for: date)?.count
    else { return nil }
    let month = calendar.dateComponents([.year, .month], from: date)
    guard let year = month.year, let number = month.month else { return nil }
    let prefix = String(format: "%04d-%02d-", year, number)
    return (prefix + "01", prefix + String(format: "%02d", length))
  }
}
