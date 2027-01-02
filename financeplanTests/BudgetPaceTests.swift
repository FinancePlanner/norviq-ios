import Foundation
import Testing
@testable import financeplan

@Suite("Budget pace")
@MainActor
struct BudgetPaceTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  private func day(_ text: String) -> Date {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 15))!
  }

  private func pace(month: String, today: String) -> BudgetPace {
    BudgetPace(monthStart: day(month), today: day(today), calendar: calendar)
  }

  private let normal = BudgetStanding(budget: 2000, planned: 0, spent: 706)

  @Test("A phone set to another calendar still counts Gregorian days")
  func gregorian() {
    // Not only the identifier: the test phone's own calendar is Gregorian too.
    #expect(BudgetPace.calendar == Calendar(identifier: .gregorian))
  }

  @Test("Mid-month counts today among the days left")
  func midMonth() {
    let pace = pace(month: "2026-12-01", today: "2026-12-12")
    #expect(pace.day == 12)
    #expect(pace.daysInMonth == 31)
    #expect(pace.daysLeft == 20)
    #expect(pace.fraction == 12.0 / 31.0)
    #expect(pace.perDay(normal) == 64.70)
  }

  @Test("What is left per day is rounded down, never up")
  func perDayIsRoundedDown() { // 1,014.50 / 20 = 50.725
    let standing = BudgetStanding(budget: 2000, planned: 1400, spent: 985.5)
    #expect(pace(month: "2026-12-01", today: "2026-12-12").perDay(standing) == 50.72)
  }

  @Test("No per-day amount when it would say nothing")
  func hiddenWhenItSaysNothing() {
    #expect(pace(month: "2026-12-01", today: "2026-12-31").perDay(normal) == nil) // last day
    #expect(pace(month: "2026-11-01", today: "2026-12-12").perDay(normal) == nil) // past
    #expect(pace(month: "2027-01-01", today: "2026-12-12").perDay(normal) == nil) // future
    let midMonth = pace(month: "2026-12-01", today: "2026-12-12")
    #expect(midMonth.perDay(BudgetStanding(budget: 0, planned: 0, spent: 5)) == nil)
    #expect(midMonth.perDay(BudgetStanding(budget: 100, planned: 0, spent: 150)) == nil)
    #expect(midMonth.perDay(BudgetStanding(budget: 100, planned: 0, spent: 100)) == nil)
  }

  @Test("Another month has a length, but no today", arguments: ["2026-11-01", "2027-01-01", "2025-12-01"])
  func otherMonths(month: String) {
    let pace = pace(month: month, today: "2026-12-12")
    #expect(pace.day == nil)
    #expect(pace.daysLeft == nil)
    #expect(pace.fraction == nil)
  }

  @Test("A month is past, current or to come")
  func when() {
    #expect(pace(month: "2026-11-01", today: "2026-12-12").when == .past)
    #expect(pace(month: "2026-12-01", today: "2026-12-31").when == .current)
    #expect(pace(month: "2027-01-01", today: "2026-12-12").when == .future)
  }

  @Test("February has 29 days in a leap year")
  func leapYear() {
    #expect(pace(month: "2028-02-01", today: "2028-02-29").daysInMonth == 29)
    #expect(pace(month: "2028-02-01", today: "2028-02-29").daysLeft == 1)
  }
}
