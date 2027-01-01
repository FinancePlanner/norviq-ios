import SwiftUI

/// The month's plan and its spending as two bars on one scale.
struct PlannedAndSpentCard: View {
  let month: BudgetMonthSummary
  let onOpenBudget: () -> Void

  private var standing: BudgetStanding { month.standing }
  private var isOver: Bool { (standing.overPlan ?? 0) > 0 }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      BudgetSectionHeader(title: "Planned and spent") { EmptyView() }
      if standing.hasPlan {
        VStack(alignment: .leading, spacing: 10) {
          bar(String(localized: "Planned"), standing.planned, color: AppTheme.Colors.tertiaryText)
          bar(
            String(localized: "Spent"), standing.spent,
            color: isOver ? AppTheme.Colors.loss : AppTheme.Colors.foreground)
          Text(verbatim: note)
            .typography(.caption)
            .monospacedDigit()
            .foregroundStyle(isOver ? AppTheme.Colors.loss : AppTheme.Colors.secondaryText)
        }
      } else {
        ReportPrompt(text: "No planned items yet", action: "Add", onTap: onOpenBudget)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("reports.plannedAndSpent")
  }

  private var note: String {
    if let over = standing.overPlan, over > 0 { return String(localized: "\(money(over)) over plan") }
    return String(localized: "\(money(standing.planned - standing.spent)) left in plan")
  }

  private func bar(_ title: String, _ amount: Double, color: Color) -> some View {
    VStack(spacing: 5) {
      HStack(spacing: 8) {
        Text(verbatim: title)
          .foregroundStyle(AppTheme.Colors.secondaryText)
        Spacer(minLength: 0)
        Text(verbatim: money(amount))
          .fontWeight(.semibold)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.foreground)
          .layoutPriority(1)
      }
      .typography(.caption)
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      ProgressBar(
        value: amount, total: max(standing.planned, standing.spent), color: color, height: 8, showPattern: false
      )
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
  }

  private func money(_ value: Double) -> String {
    MoneyFormatter.string(value, currencyCode: month.currencyCode)
  }
}
