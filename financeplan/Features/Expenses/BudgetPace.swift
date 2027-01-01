import Foundation

/// Where today falls in a budget month, and what is left per day of it.
/// A month other than the current one has a length, but no today.
nonisolated struct BudgetPace: Equatable, Sendable {
  enum When: Equatable, Sendable { case past, current, future }

  let when: When
  let day: Int?
  let daysInMonth: Int
  /// Today counts as one of them.
  let daysLeft: Int?

  /// Budget months are Gregorian, whatever calendar the phone shows.
  static let calendar = Calendar(identifier: .gregorian)

  init(monthStart: Date, today: Date, calendar: Calendar = Self.calendar) {
    daysInMonth = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
    if calendar.isDate(monthStart, equalTo: today, toGranularity: .month) {
      let day = calendar.component(.day, from: today)
      self.day = day
      when = .current
      daysLeft = daysInMonth - day + 1
    } else {
      day = nil
      daysLeft = nil
      when = monthStart < today ? .past : .future
    }
  }

  var fraction: Double? {
    day.map { Double($0) / Double(daysInMonth) }
  }

  /// What is left of the budget for each day left. Nil when it would say
  /// nothing: on the last day, in another month, or with nothing left.
  func perDay(_ standing: BudgetStanding) -> Double? {
    guard let daysLeft, standing.budget > 0 else { return nil }
    return Self.perDay(left: standing.left, daysLeft: daysLeft)
  }

  static func perDay(left: Double, daysLeft: Int) -> Double? {
    guard daysLeft > 1, left > 0, left.isFinite else { return nil }
    // Rounded down, so that the days never add up to more than what is left.
    // `Decimal`, because 64.70 as a `Double` can be cut to 64.69.
    let perDay = cents(cents(Decimal(left), .plain) / Decimal(daysLeft), .down)
    return perDay > 0 ? NSDecimalNumber(decimal: perDay).doubleValue : nil
  }

  private static func cents(_ amount: Decimal, _ mode: Decimal.RoundingMode) -> Decimal {
    var amount = amount
    var result = Decimal()
    NSDecimalRound(&result, &amount, 2, mode)
    return result
  }
}
