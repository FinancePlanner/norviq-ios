import Foundation
import StockPlanShared

/// The plan item a form was given or the user picked, with the date and the
/// pillar the expense had then. Another month or pillar hides the link; going
/// back brings it back, so a slip in a picker does not lose it.
nonisolated struct PlanLinkChoice: Equatable {
  var itemID: UUID?
  var date: Date
  var pillar: BudgetPillar

  /// `items` is the plan of the new date's month.
  func itemID(on newDate: Date, pillar newPillar: BudgetPillar, items: [BudgetPlanItem]) -> UUID? {
    let link = ExpensePlanLink.itemID(itemID, movedFrom: date, to: newDate, items: items)
    return newPillar == pillar ? link : ExpensePlanLink.itemID(link, changedTo: newPillar, items: items)
  }
}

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
