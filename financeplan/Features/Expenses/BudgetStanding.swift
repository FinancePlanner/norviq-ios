import Foundation

/// One month's spending against its budget and its plan, for Budget and Reports.
///
/// Two amounts that must never share a label:
/// - `budget`: the money the month has, its net income figure.
/// - `planned`: the sum of the month's planned items, which can be 0 while
///   there is a budget.
nonisolated struct BudgetStanding: Equatable, Sendable {
  enum State: Equatable, Sendable {
    case noBudget
    /// A budget, with nothing planned inside it.
    case noPlan
    case withinBudget
    case overBudget
  }

  let budget: Double
  let planned: Double
  let spent: Double

  var state: State {
    if budget <= 0 { return .noBudget }
    if spent > budget { return .overBudget }
    return hasPlan ? .withinBudget : .noPlan
  }

  /// Without planned items there is nothing to be over or under.
  var hasPlan: Bool { planned > 0 }

  var left: Double { budget - spent }

  /// Positive when spending has passed the plan. Nil without one.
  var overPlan: Double? {
    hasPlan ? max(spent - planned, 0) : nil
  }

  /// Whole percent of the budget spent. Nil without a budget, never 0.
  var spentPercent: Int? { Self.percent(spent, of: budget) }

  /// What is left, as the rest of `spentPercent`, so the two always make 100.
  /// Negative once spending has passed the budget.
  var leftPercent: Int? { spentPercent.map { 100 - $0 } }

  /// Whole percent of the plan spent. Nil without a plan.
  var planPercent: Int? { Self.percent(spent, of: planned) }

  /// Rounded, not cut off: 64.7 is 65. Nil when there is no whole to compare with.
  static func percent(_ part: Double, of whole: Double) -> Int? {
    guard whole > 0, part.isFinite, whole.isFinite else { return nil }
    let percent = (part / whole * 100).rounded()
    // `Int(_:)` traps on a value it cannot hold.
    guard abs(percent) < 1_000_000 else { return nil }
    return Int(percent)
  }

  /// A part's share for a label: a part never reads as nothing, nor as everything.
  static func shareText(_ part: Double, of whole: Double) -> String? {
    guard let percent = percent(part, of: whole) else { return nil }
    if percent == 0, part > 0 { return "<1%" }
    if percent == 100, part < whole { return ">99%" }
    return "\(percent)%"
  }
}
