import Foundation
import StockPlanShared

/// What a month's spending went to, for the bars in Reports.
/// All amounts are the user's share.
struct CategorySpending: Identifiable, Equatable {
  let id: String
  let title: String
  let amount: Double
  /// How many expenses; nil when only the total is known.
  let entries: Int?
  /// The part of `amount` that planned items cover; the rest is outside the plan.
  let covered: Double
  /// What those items plan together; nil when none covers it.
  let planned: Double?

  /// The month's expenses by category, the largest first.
  ///
  /// The plan has items, not categories, so a category's plan is every item that
  /// covers some of its spending, or that is planned for it. An item that covers
  /// two categories is part of both plans: these are never added up.
  static func rows(
    activities: [BudgetActivity], items: [BudgetPlanItem], names: SpendingCategoryNames
  ) -> [CategorySpending] {
    let cover = BudgetPlanCover(items: items, activities: activities)
    var covered: [String: Double] = [:]
    var covering: [String: Set<UUID>] = [:]
    for activity in activities {
      let found = cover.items(for: activity)
      guard !found.isEmpty else { continue }
      covered[names.key(for: activity), default: 0] += activity.myAmount
      covering[names.key(for: activity), default: []].formUnion(found.map(\.id))
    }

    let byCategory = Dictionary(grouping: activities, by: names.key(for:))
    return sorted(
      names.chips(for: activities).map { category in
        let expenses = byCategory[category.key] ?? []
        return CategorySpending(
          id: category.key, title: category.title, amount: expenses.reduce(0) { $0 + $1.myAmount },
          entries: expenses.count, covered: covered[category.key] ?? 0,
          planned: covering[category.key].map { ids in
            items.filter { ids.contains($0.id) || $0.categoryId == category.key }.reduce(0) { $0 + $1.myPlannedAmount }
          })
      })
  }

  /// The pillar totals the server sends with the month, for when its expenses
  /// could not be loaded.
  static func pillars(of month: BudgetMonthSummary) -> [CategorySpending] {
    sorted(
      month.myPillarActuals.compactMap { pillar, amount in
        guard amount != 0 else { return nil }
        let planned = month.myPillarPlans[pillar] ?? 0
        return CategorySpending(
          id: "pillar:" + pillar.rawValue, title: pillar.title, amount: amount, entries: nil,
          covered: planned > 0 ? amount : 0, planned: planned > 0 ? planned : nil)
      })
  }

  /// The rows, or nil when they are not what the month's total says was spent:
  /// a list that stopped half-way, or one read before the total changed.
  static func matching(_ rows: [CategorySpending], spent: Double) -> [CategorySpending]? {
    abs(rows.reduce(0) { $0 + $1.amount } - spent) < 0.005 ? rows : nil
  }

  private static func sorted(_ rows: [CategorySpending]) -> [CategorySpending] {
    rows.sorted { ($1.amount, $0.title) < ($0.amount, $1.title) }
  }
}

/// The month's spending that is split with a partner.
struct SharedSpending: Equatable {
  let total: Double
  let mine: Double

  /// Nil when nothing was shared.
  init?(_ activities: [BudgetActivity]) {
    let shared = activities.filter { $0.splitMode == .shared }
    guard !shared.isEmpty else { return nil }
    total = shared.reduce(0) { $0 + $1.amount }
    mine = shared.reduce(0) { $0 + $1.myAmount }
  }
}
