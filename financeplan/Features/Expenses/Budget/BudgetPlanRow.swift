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
    let cover = BudgetPlanCover(items: items, activities: activities)
    var spent: [UUID: Double] = [:]
    for activity in activities {
      let sharing = cover.items(for: activity)
      let planned = sharing.reduce(0) { $0 + $1.myPlannedAmount }
      for item in sharing {
        let part = planned > 0 ? item.myPlannedAmount / planned : 1 / Double(sharing.count)
        spent[item.id, default: 0] += sharing.count > 1 ? activity.myAmount * part : activity.myAmount
      }
    }

    let planned = items.map { item in
      BudgetPlanRow(
        id: "item:\(item.id)", itemID: item.id, title: item.title, spent: spent[item.id] ?? 0,
        planned: item.myPlannedAmount)
    }
    let unplanned = activities.filter { cover.items(for: $0).isEmpty }
    let rest = names.chips(for: unplanned).map { category in
      BudgetPlanRow(
        id: "category:\(category.key)", itemID: nil, title: category.title,
        spent: unplanned.filter { names.key(for: $0) == category.key }.reduce(0) { $0 + $1.myAmount },
        planned: nil)
    }
    return planned + rest
  }
}

/// Which planned items an expense counts for.
///
/// This is the server's rule (`calculate` in its budgeting package), because
/// its alerts, the reallocation plan and the months within plan use it: an item
/// with linked expenses counts only those, any other what has its category, or
/// its name. Items that match the same spending share it by what they plan, or
/// equally when they plan nothing.
struct BudgetPlanCover {
  /// What an expense without a link is matched by: its category, or its name
  /// when it has none.
  private enum Match: Hashable {
    case category(String), title(String)

    init(categoryID: String?, title: String) {
      self = categoryID.map(Match.category) ?? .title(title.normalizedBudgetKey)
    }
  }

  private let byID: [UUID: BudgetPlanItem]
  private let byMatch: [Match: [BudgetPlanItem]]

  init(items: [BudgetPlanItem], activities: [BudgetActivity]) {
    let linked = Set(activities.compactMap(\.linkedPlanItemID))
    byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    byMatch = Dictionary(grouping: items.filter { !linked.contains($0.id) }) {
      Match(categoryID: $0.categoryId, title: $0.title)
    }
  }

  /// Empty for spending outside the plan. A link to an item that is gone
  /// covers nothing.
  func items(for activity: BudgetActivity) -> [BudgetPlanItem] {
    if let itemID = activity.linkedPlanItemID { return byID[itemID].map { [$0] } ?? [] }
    return byMatch[Match(categoryID: activity.categoryId, title: activity.title)] ?? []
  }
}
