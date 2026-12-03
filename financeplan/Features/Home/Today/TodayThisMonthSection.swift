import SwiftUI

/// "This month": spending against the budget, and how the goals are doing.
/// The spending row reads the current calendar month only (loader), never a
/// stale month's figures.
struct TodayThisMonthSection: View {
  let month: TodayState.ThisMonth

  private var locale: Locale { MoneyFormatter.defaultLocale }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("This month")
        .typography(.headline)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)

      GlassCard {
        VStack(alignment: .leading, spacing: 0) {
          spendingRow
          Divider().padding(.vertical, 8)
          goalsRow
        }
      }
    }
    .accessibilityIdentifier("today.thisMonth")
  }

  // MARK: - Rows

  @ViewBuilder private var spendingRow: some View {
    if let spending = month.spending {
      VStack(alignment: .leading, spacing: 8) {
        Text("Spending this month")
          .typography(.small, weight: .semibold)
          .foregroundStyle(AppTheme.Colors.secondaryText)
        Text(verbatim: Self.spentOfText(spending, locale: locale))
          .typography(.numeric)
        // Spending has no direction, so the bar uses the series colour, not gain or loss.
        ProgressBar(value: spending.spent, total: spending.planned, color: AppTheme.Colors.foreground)
        HStack {
          Text(verbatim: Self.leftText(spending, locale: locale))
          Spacer()
          Text(verbatim: Self.paceText(spending, locale: locale))
        }
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .accessibilityElement(children: .combine)
    } else {
      Text(verbatim: Self.spendingTitle(month, locale: locale))
        .typography(.body)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
  }

  private var goalsRow: some View {
    let behind = (month.goals?.behind ?? 0) > 0
    return HStack(spacing: 8) {
      Text("Goals")
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Spacer()
      Text(verbatim: Self.goalsText(month.goals, locale: locale))
        .typography(.body)
        // Warning only when something is behind; colour is never the only signal (text says so).
        .foregroundStyle(behind ? AppTheme.Colors.warning : AppTheme.Colors.foreground)
    }
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  // MARK: - Copy

  /// The row title when there is no budget: never a "0% of" bar.
  static func spendingTitle(_ month: TodayState.ThisMonth, locale: Locale) -> String {
    TodayCopy.string("Set your %@ budget", locale: locale, TodayCopy.monthName(month.month, locale: locale))
  }

  static func spentOfText(_ spending: TodayThisMonthSpending, locale: Locale) -> String {
    TodayCopy.string(
      "%@ of %@", locale: locale,
      MoneyFormatter.string(spending.spent, currencyCode: spending.currency, locale: locale),
      MoneyFormatter.string(spending.planned, currencyCode: spending.currency, locale: locale))
  }

  static func leftText(_ spending: TodayThisMonthSpending, locale: Locale) -> String {
    if spending.remaining < 0 {
      return TodayCopy.string(
        "%@ over", locale: locale,
        MoneyFormatter.string(-spending.remaining, currencyCode: spending.currency, locale: locale))
    }
    return TodayCopy.string(
      "%@ left", locale: locale,
      MoneyFormatter.string(spending.remaining, currencyCode: spending.currency, locale: locale))
  }

  /// "11 days · €37.55/day"; no per-day figure once the budget is spent.
  static func paceText(_ spending: TodayThisMonthSpending, locale: Locale) -> String {
    let days =
      spending.daysLeft == 1
      ? TodayCopy.string("1 day", locale: locale)
      : TodayCopy.string("%lld days", locale: locale, spending.daysLeft)
    guard spending.remaining > 0, spending.daysLeft > 0 else { return days }
    let perDay = MoneyFormatter.string(
      spending.remaining / Double(spending.daysLeft), currencyCode: spending.currency, locale: locale)
    return days + " · " + TodayCopy.string("%@/day", locale: locale, perDay)
  }

  static func goalsText(_ goals: TodayThisMonthGoals?, locale: Locale) -> String {
    guard let goals else { return TodayCopy.string("No goals yet", locale: locale) }
    return TodayCopy.string("%lld active, %lld behind", locale: locale, goals.active, goals.behind)
  }
}
