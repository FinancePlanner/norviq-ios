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

  /// What an expense without a link is matched by: its category, or its name
  /// when it has none.
  private enum Match: Hashable {
    case category(String), title(String)

    init(categoryID: String?, title: String) {
      self = categoryID.map(Match.category) ?? .title(title.normalizedBudgetKey)
    }
  }

  /// The planned items in their order, then the rest of the spending by
  /// category. Each expense counts once, so the rows add up to what was spent.
  ///
  /// Which item an expense counts for is the server's rule (`calculate` in its
  /// budgeting package), because its alerts, the reallocation plan and the
  /// months within plan use it: an item with linked expenses counts only those,
  /// any other what has its category, or its name. Items that match the same
  /// spending share it by what they plan, or equally when they plan nothing.
  static func rows(
    items: [BudgetPlanItem], activities: [BudgetActivity], names: SpendingCategoryNames
  ) -> [BudgetPlanRow] {
    var linked: [UUID: Double] = [:]
    var matched: [Match: Double] = [:]
    for activity in activities {
      if let itemID = activity.linkedPlanItemID {
        linked[itemID, default: 0] += activity.myAmount
      } else {
        matched[Match(categoryID: activity.categoryId, title: activity.title), default: 0] += activity.myAmount
      }
    }
    let sharing = Dictionary(grouping: items.filter { linked[$0.id] == nil }) {
      Match(categoryID: $0.categoryId, title: $0.title)
    }

    func spent(on item: BudgetPlanItem) -> Double {
      if let linked = linked[item.id] { return linked }
      let match = Match(categoryID: item.categoryId, title: item.title)
      let spent = matched[match] ?? 0
      let others = sharing[match] ?? []
      guard others.count > 1 else { return spent }
      let planned = others.reduce(0) { $0 + $1.myPlannedAmount }
      return planned > 0 ? spent * item.myPlannedAmount / planned : spent / Double(others.count)
    }

    let itemIDs = Set(items.map(\.id))
    let unplanned = activities.filter { activity in
      // A link to an item that is gone covers nothing.
      if let itemID = activity.linkedPlanItemID { return !itemIDs.contains(itemID) }
      return sharing[Match(categoryID: activity.categoryId, title: activity.title)] == nil
    }

    let planned = items.map { item in
      BudgetPlanRow(
        id: "item:\(item.id)", itemID: item.id, title: item.title, spent: spent(on: item),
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
