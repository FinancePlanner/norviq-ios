import SwiftUI

/// The top of Budget: what is left of the month, how far the month is, and the
/// plan beside what was spent.
struct BudgetHero: View {
  let standing: BudgetStanding
  let pace: BudgetPace
  let monthName: String
  /// The partner's part of shared spending; nil when there is none.
  let partnerPart: Double?
  let partnerName: String
  /// The budget's currency; nil prints " —" (see `MoneyFormatter`).
  let currencyCode: String?
  let onSetBudget: () -> Void

  private var hasBudget: Bool { standing.state != .noBudget }
  private var isOver: Bool { standing.state == .overBudget }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      VStack(alignment: .leading, spacing: 6) {
        figures
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("expenses.hero")
        if !hasBudget { setBudget }
      }
      if standing.hasPlan, hasBudget {
        VStack(alignment: .leading, spacing: 16) {
          Divider()
          BudgetAmountColumns(items: planColumns)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var figures: some View {
    VStack(alignment: .leading, spacing: 6) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: Self.label(standing, when: pace.when, monthName: monthName))
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.secondaryText)
        // "Over budget" already says which way, so the amount has no minus.
        Text(verbatim: money(hasBudget ? abs(standing.left) : standing.spent))
          .typography(.heading, weight: .semibold)
          .monospacedDigit()
          .foregroundStyle(isOver ? AppTheme.Colors.loss : AppTheme.Colors.foreground)
          .lineLimit(1)
          .minimumScaleFactor(0.4)
      }

      if hasBudget {
        BudgetLine(standing: standing, today: pace.fraction)
          .padding(.vertical, 6)
          .accessibilityHidden(true)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            spentText
            Spacer(minLength: 0)
            dayText
          }
          VStack(alignment: .leading, spacing: 2) {
            spentText
            dayText
          }
        }
        .typography(.nano)
        .monospacedDigit()
        .foregroundStyle(AppTheme.Colors.secondaryText)

        if let perDay = pace.perDay(standing), let daysLeft = pace.daysLeft {
          Text("\(money(perDay)) a day for the \(daysLeft) days left")
            .typography(.small)
            .monospacedDigit()
            .foregroundStyle(AppTheme.Colors.foreground)
        }
        if let partnerPart {
          Text("Your share only. \(partnerName) pays \(money(partnerPart))")
            .typography(.nano)
            .monospacedDigit()
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
      }
    }
  }

  private var spentText: some View {
    Text("\("\(Self.spentPercent(standing))%") of \(money(standing.budget)) spent")
  }

  @ViewBuilder private var dayText: some View {
    switch pace.when {
    case .current: Text("day \(pace.day ?? 1) of \(pace.daysInMonth)")
    case .past: Text("month ended")
    case .future: EmptyView()
    }
  }

  private var setBudget: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Set a budget to see what is left each day.")
        .typography(.small)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Button(action: onSetBudget) {
        Text("Set budget")
          .typography(.small, weight: .semibold)
          .foregroundStyle(AppTheme.Colors.onTint)
          .padding(.horizontal, 20)
          .frame(minHeight: 44)
          .background(AppTheme.Colors.tint, in: .rect(cornerRadius: AppTheme.Radius.control))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("expenses.editSalaryButton")
      .guidedTarget(.budgetSalary, in: .expenses)
    }
  }

  private var planColumns: [BudgetAmountColumns.Item] {
    let overPlan = standing.overPlan ?? 0
    let isOverPlan = overPlan > 0
    return [
      .init(title: String(localized: "Planned"), amount: money(standing.planned)),
      .init(title: String(localized: "Spent"), amount: money(standing.spent)),
      .init(
        title: isOverPlan ? String(localized: "Over plan") : String(localized: "Left in plan"),
        amount: money(isOverPlan ? overPlan : standing.planned - standing.spent),
        color: isOverPlan ? AppTheme.Colors.loss : AppTheme.Colors.foreground)
    ]
  }

  private func money(_ value: Double) -> String {
    MoneyFormatter.string(value, currencyCode: currencyCode)
  }

  /// Refunds can be more than the spending; nothing of the budget is spent then.
  static func spentPercent(_ standing: BudgetStanding) -> Int {
    max(0, standing.spentPercent ?? 0)
  }

  static func label(_ standing: BudgetStanding, when: BudgetPace.When, monthName: String) -> String {
    switch (standing.state, when) {
    case (.overBudget, _): String(localized: "Over budget")
    case (.noBudget, .current): String(localized: "Spent this month")
    case (.noBudget, _): String(localized: "Spent in \(monthName)")
    case (_, .current): String(localized: "Left this month")
    case (_, .past): String(localized: "Left at the end of \(monthName)")
    case (_, .future): String(localized: "Left in \(monthName)")
    }
  }
}

/// How much of the budget is spent, with a mark for how far the month is.
private struct BudgetLine: View {
  let standing: BudgetStanding
  /// Part of the month that has passed; nil in another month.
  let today: Double?

  private var isOver: Bool { standing.state == .overBudget }

  var body: some View {
    ProgressBar(
      value: standing.spent, total: standing.budget,
      color: isOver ? AppTheme.Colors.loss : AppTheme.Colors.foreground, showPattern: false
    )
    .overlay {
      if let today {
        GeometryReader { proxy in
          Capsule()
            .fill(AppTheme.Colors.tint)
            .frame(width: 2, height: 16)
            .position(x: proxy.size.width * today, y: proxy.size.height / 2)
        }
      }
    }
  }
}
