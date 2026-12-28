import Foundation
import StockPlanShared

/// The link from an expense to an item of the plan. Every month has a plan of
/// its own, so a link is only good in the item's month.
nonisolated enum ExpensePlanLink {
  /// The link after the expense's date changed; `items` is the plan of the new
  /// month. Within a month the link stays, also when that plan is not loaded.
  static func itemID(_ itemID: UUID?, movedFrom old: Date, to new: Date, items: [BudgetPlanItem]) -> UUID? {
    if Calendar(identifier: .gregorian).isDate(old, equalTo: new, toGranularity: .month) { return itemID }
    return items.contains { $0.id == itemID } ? itemID : nil
  }

  /// The link after the user chose another pillar. The form lists that pillar's
  /// items only, so a link to any other could not be seen.
  static func itemID(_ itemID: UUID?, changedTo pillar: BudgetPillar, items: [BudgetPlanItem]) -> UUID? {
    items.contains { $0.id == itemID && $0.pillar == pillar } ? itemID : nil
  }
}
