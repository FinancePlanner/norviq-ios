import Foundation

nonisolated enum FocusKind: String, Codable, Sendable { case budget, goals, rebalance, earnings, setup }

nonisolated struct FocusInput: Codable, Sendable, Equatable {
  struct Budget: Codable, Sendable, Equatable { let spent: Double; let planned: Double }
  struct Goal: Codable, Sendable, Equatable { let id: String; let title: String; let driftState: String }
  struct Alert: Codable, Sendable, Equatable {
    let id: String; let scopeName: String; let driftBasisPoints: Int; let thresholdBasisPoints: Int; let status: String
  }
  struct Earning: Codable, Sendable, Equatable { let symbol: String; let date: String }
  /// `done` holds "add_holding" | "set_budget" | "set_goal". `order` is the guided card's step
  /// order (the server's guidedStartOrder); nil, as in a snapshot saved before it, is the default.
  struct Setup: Codable, Sendable, Equatable {
    let cardVisible: Bool
    let done: [String]
    var order: [String]?
  }

  let budget: Budget?
  let goals: [Goal]
  let alerts: [Alert]
  let earnings: [Earning]
  let heldSymbols: [String]
  /// nil when the onboarding progress could not be read: setup is unknown, so no setup item.
  let setup: Setup?

  /// The same input with the guided setup read now, so the setup item follows
  /// the coordinator rather than the snapshot the last load took.
  func replacingSetup(_ setup: Setup?) -> FocusInput {
    FocusInput(
      budget: budget, goals: goals, alerts: alerts, earnings: earnings, heldSymbols: heldSymbols, setup: setup)
  }
}

nonisolated struct FocusItem: Codable, Sendable, Equatable, Identifiable {
  let kind: FocusKind
  let key: String
  let params: FocusParams
  var id: String { key }
}

/// Decodes the fixture's per-kind params; unused fields are nil.
nonisolated struct FocusParams: Codable, Sendable, Equatable {
  var state: String?
  var month: String?
  var spent: Double?
  var planned: Double?
  var remaining: Double?
  var daysLeft: Int?
  var count: Int?
  var goalId: String?
  var title: String?
  var alertId: String?
  var scopeName: String?
  var driftBasisPoints: Int?
  var thresholdBasisPoints: Int?
  var symbols: [String]?
  var date: String?
  var step: String?
}

/// The Today focus rules, from the shared fixture `docs/design-system-fixtures/focus.json`.
nonisolated enum TodayFocus {
  private static let maxItems = 3
  private static let setupSteps = ["add_holding", "set_budget", "set_goal"]

  /// `today` is "yyyy-MM-dd" in the user's calendar.
  static func items(_ input: FocusInput, today: String, dismissed: Set<String>) -> [FocusItem] {
    let all = [
      budget(input.budget, today: today),
      goals(input.goals),
      rebalance(input.alerts),
      earnings(input.earnings, held: input.heldSymbols, today: today),
      setup(input.setup)
    ]
    return Array(all.compactMap { $0 }.filter { !dismissed.contains($0.key) }.prefix(maxItems))
  }

  // MARK: Rules

  private static func budget(_ budget: FocusInput.Budget?, today: String) -> FocusItem? {
    guard let budget, budget.planned > 0, let days = dayCount(today) else { return nil }
    let state: String
    if budget.spent >= budget.planned {
      state = "over"
    } else if budget.spent >= 0.9 * budget.planned {
      state = "near"
    } else {
      return nil
    }
    let month = String(today.prefix(7))
    let params = FocusParams(
      state: state, month: month, spent: budget.spent, planned: budget.planned,
      remaining: budget.planned - budget.spent, daysLeft: days.monthLength - days.day + 1)
    return FocusItem(kind: .budget, key: "budget:\(month):\(state)", params: params)
  }

  private static func goals(_ goals: [FocusInput.Goal]) -> FocusItem? {
    let behind = goals.filter { $0.driftState == "behind" }
    guard let first = behind.first else { return nil }
    let key = "goals-behind:" + behind.map(\.id).sorted().joined(separator: ",")
    return FocusItem(
      kind: .goals, key: key,
      params: FocusParams(count: behind.count, goalId: first.id, title: first.title))
  }

  private static func rebalance(_ alerts: [FocusInput.Alert]) -> FocusItem? {
    var best: FocusInput.Alert?
    for alert in alerts where alert.status == "open" {
      if let current = best, abs(alert.driftBasisPoints) <= abs(current.driftBasisPoints) { continue }
      best = alert
    }
    guard let best else { return nil }
    return FocusItem(
      kind: .rebalance, key: "rebalance:\(best.id)",
      params: FocusParams(
        alertId: best.id, scopeName: best.scopeName,
        driftBasisPoints: best.driftBasisPoints, thresholdBasisPoints: best.thresholdBasisPoints))
  }

  private static func earnings(_ events: [FocusInput.Earning], held: [String], today: String) -> FocusItem? {
    guard let end = addingDays(7, to: today) else { return nil }
    let heldSet = Set(held.map { $0.uppercased() })
    let upcoming =
      events
      .map { (symbol: $0.symbol.uppercased(), date: $0.date) }
      .filter { heldSet.contains($0.symbol) && $0.date >= today && $0.date <= end }
      .sorted { ($0.date, $0.symbol) < ($1.date, $1.symbol) }
    guard let earliest = upcoming.first?.date else { return nil }
    var symbols: [String] = []
    for event in upcoming where !symbols.contains(event.symbol) { symbols.append(event.symbol) }
    let key = "earnings:\(earliest):" + symbols.sorted().joined(separator: ",")
    return FocusItem(kind: .earnings, key: key, params: FocusParams(symbols: symbols, date: earliest))
  }

  private static func setup(_ setup: FocusInput.Setup?) -> FocusItem? {
    guard let setup, !setup.cardVisible else { return nil }
    // The guided card's order first, so this item names the step the card would; unknown ids are
    // skipped and any step the order leaves out follows in the default order.
    let order = (setup.order ?? []).filter(setupSteps.contains) + setupSteps
    guard let step = order.first(where: { !setup.done.contains($0) }) else { return nil }
    return FocusItem(kind: .setup, key: "setup:\(step)", params: FocusParams(step: step))
  }

  // MARK: Dates

  /// Gregorian in UTC, so the device time zone can never move a calendar day.
  private static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }()

  private static func components(_ ymd: String) -> DateComponents? {
    let parts = ymd.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return DateComponents(year: parts[0], month: parts[1], day: parts[2])
  }

  private static func dayCount(_ ymd: String) -> (day: Int, monthLength: Int)? {
    guard let comps = components(ymd), let date = calendar.date(from: comps),
      let range = calendar.range(of: .day, in: .month, for: date), let day = comps.day
    else { return nil }
    return (day, range.count)
  }

  private static func addingDays(_ days: Int, to ymd: String) -> String? {
    guard let comps = components(ymd), let date = calendar.date(from: comps),
      let moved = calendar.date(byAdding: .day, value: days, to: date)
    else { return nil }
    let c = calendar.dateComponents([.year, .month, .day], from: moved)
    guard let y = c.year, let m = c.month, let d = c.day else { return nil }
    return String(format: "%04d-%02d-%02d", y, m, d)
  }
}
