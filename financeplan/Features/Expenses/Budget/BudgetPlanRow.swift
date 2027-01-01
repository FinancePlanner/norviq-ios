import Foundation

/// One line of the month's plan, or spending that no line of it covers.
/// All amounts are the user's share.
struct BudgetPlanRow: Identifiable, Equatable {
  let id: String
  /// The planned item to edit; nil for spending outside the plan.
  let itemID: UUID?
  let title: String
  let spent: Double
  let planned: Double?

  /// Nil when nothing is over, and for spending outside the plan. Less than
  /// half a cent is a rounding rest, not an overrun.
  var overBy: Double? {
    guard let planned, spent - planned >= 0.005 else { return nil }
    return spent - planned
  }

  /// The planned items in their order, then the rest of the spending by
  /// category. Each expense counts once, so the rows add up to what was spent.
  static func rows(
    items: [BudgetPlanItem], activities: [BudgetActivity], names: SpendingCategoryNames
  ) -> [BudgetPlanRow] {
    var spentOnItem: [UUID: Double] = [:]
    var unplanned: [BudgetActivity] = []
    for activity in activities {
      if let item = items.first(where: { $0.covers(activity) }) {
        spentOnItem[item.id, default: 0] += activity.myAmount
      } else {
        unplanned.append(activity)
      }
    }

    let planned = items.map { item in
      BudgetPlanRow(
        id: "item:\(item.id)", itemID: item.id, title: item.title, spent: spentOnItem[item.id] ?? 0,
        planned: item.myPlannedAmount)
    }
    let rest = names.chips(for: unplanned).map { category in
      BudgetPlanRow(
        id: "category:\(category.key)", itemID: nil, title: category.title,
        spent: unplanned.filter { names.key(for: $0) == category.key }.reduce(0) { $0 + $1.myAmount },
        planned: nil)
    }
    return planned + rest
  }
}
