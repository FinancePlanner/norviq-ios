import Foundation
import StockPlanShared

/// What an expense is filed under: its category, or its pillar when it has
/// none or the category no longer exists.
struct SpendingCategoryNames {
  private let names: [String: String]

  init(_ categories: [ExpenseCategoryResponse]) {
    names = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
  }

  func key(for activity: BudgetActivity) -> String {
    if let id = activity.categoryId, names[id] != nil { return id }
    return "pillar:" + activity.pillar.rawValue
  }

  func title(for activity: BudgetActivity) -> String {
    activity.categoryId.flatMap { names[$0] } ?? activity.pillar.title
  }

  /// In order of first appearance.
  func chips(for activities: [BudgetActivity]) -> [(key: String, title: String)] {
    var seen = Set<String>()
    return activities.compactMap { activity in
      let key = key(for: activity)
      return seen.insert(key).inserted ? (key, title(for: activity)) : nil
    }
  }
}

/// The search and the category chosen over a month's spending.
struct SpendingFilter: Equatable {
  var search = ""
  var categoryKey: String?

  func matches(_ activity: BudgetActivity, in names: SpendingCategoryNames) -> Bool {
    if let categoryKey, names.key(for: activity) != categoryKey { return false }
    let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty
      || activity.title.localizedStandardContains(text)
      || names.title(for: activity).localizedStandardContains(text)
  }

  /// For another month: what was typed for the last one could hide all of its spending.
  mutating func startMonth(with activities: [BudgetActivity], names: SpendingCategoryNames) {
    search = ""
    keepCategory(presentIn: activities, names: names)
  }

  /// A category the month does not have, or no longer has, would hide all of its spending.
  mutating func keepCategory(presentIn activities: [BudgetActivity], names: SpendingCategoryNames) {
    guard let categoryKey else { return }
    if !activities.contains(where: { names.key(for: $0) == categoryKey }) { self.categoryKey = nil }
  }
}
