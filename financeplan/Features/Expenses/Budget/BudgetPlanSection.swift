import StockPlanShared
import SwiftUI

/// The month's plan as rows, each with what was spent of it, then the spending
/// no item covers.
struct BudgetPlanSection: View {
  let items: [BudgetPlanItem]
  let rows: [BudgetPlanRow]
  let currencyCode: String?
  /// "Within plan in 5 of 6 months"; nil before the first month has finished.
  let planMonths: String?
  let canReallocate: Bool
  let recurringTemplates: [RecurringTemplateResponse]
  let onAdd: () -> Void
  let onEdit: (BudgetPlanItem) -> Void
  let onDelete: (BudgetPlanItem) -> Void
  let onReallocate: () -> Void
  let onLogRecurring: (RecurringTemplateResponse) -> Void
  let onManageRecurring: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 28) {
      VStack(alignment: .leading, spacing: 0) {
        BudgetSectionHeader(title: "Plan") {
          Button(action: onAdd) { Text("Add").budgetLinkArea() }
            .accessibilityLabel("Add planned item")
            .accessibilityIdentifier("expenses.addPlanItemButton")
        }
        if items.isEmpty {
          Text("No planned items yet")
            .typography(.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.vertical, 4)
        } else {
          ForEach(rows) { row in
            planRow(row)
            Divider()
          }
        }
        if let planMonths {
          Text(verbatim: planMonths)
            .typography(.nano)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.top, 12)
            .accessibilityIdentifier("budget.planMonths")
        }
        if canReallocate {
          Button(action: onReallocate) {
            Text("View reallocation plan")
              .typography(.small, weight: .semibold)
              .foregroundStyle(AppTheme.Colors.tint)
              .frame(minHeight: 44)
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityHint("Moves next month's spending targets into the Investments budget; no money is transferred")
        }
      }

      if !recurringTemplates.isEmpty { recurring }
    }
  }

  // MARK: - Plan

  @ViewBuilder private func planRow(_ row: BudgetPlanRow) -> some View {
    if let item = items.first(where: { $0.id == row.itemID }) {
      Button { onEdit(item) } label: { rowContent(row, note: note(row, item: item)) }
        .buttonStyle(.plain)
        .accessibilityIdentifier("expenses.planRow")
        .accessibilityAction(named: Text("Delete")) { onDelete(item) }
        .contextMenu {
          Button("Edit", systemImage: "pencil") { onEdit(item) }
          Button("Delete", systemImage: "trash", role: .destructive) { onDelete(item) }
        }
    } else {
      rowContent(row, note: String(localized: "Not in plan"))
        .accessibilityElement(children: .combine)
    }
  }

  private func rowContent(_ row: BudgetPlanRow, note: String?) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          title(row)
          Spacer(minLength: 0)
          amounts(row)
        }
        VStack(alignment: .leading, spacing: 4) {
          title(row)
          amounts(row).minimumScaleFactor(0.6)
        }
      }
      if let planned = row.planned {
        ProgressBar(
          value: row.spent, total: planned,
          color: row.overBy == nil ? AppTheme.Colors.secondaryText : AppTheme.Colors.loss, height: 4, showPattern: false
        )
        .accessibilityHidden(true)
      }
      if let note {
        Text(verbatim: note)
          .typography(.caption)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .padding(.vertical, 8)
    .contentShape(.rect)
  }

  private func title(_ row: BudgetPlanRow) -> some View {
    Text(verbatim: row.title)
      .typography(.small, weight: .medium)
      .foregroundStyle(AppTheme.Colors.foreground)
      .multilineTextAlignment(.leading)
  }

  private func amounts(_ row: BudgetPlanRow) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Text(verbatim: money(row.spent))
        .typography(.small, weight: .medium)
        .foregroundStyle(AppTheme.Colors.foreground)
      if let planned = row.planned {
        Text("of \(money(planned))")
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
    }
    .monospacedDigit()
    .lineLimit(1)
  }

  private func note(_ row: BudgetPlanRow, item: BudgetPlanItem) -> String? {
    var parts: [String] = []
    if let overBy = row.overBy { parts.append(String(localized: "\(money(overBy)) over plan")) }
    if item.isSubscription { parts.append(String(localized: "Subscription")) }
    if item.splitMode == .shared { parts.append(String(localized: "Shared, your part")) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  // MARK: - Recurring

  private var recurring: some View {
    VStack(alignment: .leading, spacing: 0) {
      BudgetSectionHeader(title: "Recurring") {
        Button(action: onManageRecurring) { Text("Manage").budgetLinkArea() }
      }
      ForEach(recurringTemplates) { template in
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: template.title)
              .typography(.small, weight: .medium)
              .foregroundStyle(AppTheme.Colors.foreground)
            Text(template.frequency == .monthly ? "Monthly" : "Weekly")
              .typography(.caption)
              .foregroundStyle(AppTheme.Colors.secondaryText)
          }
          Spacer(minLength: 0)
          Text(verbatim: money(template.amount))
            .typography(.small, weight: .medium)
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(AppTheme.Colors.foreground)
          Button { onLogRecurring(template) } label: {
            Text("Log")
              .typography(.small, weight: .semibold)
              .foregroundStyle(AppTheme.Colors.tint)
              .budgetLinkArea()
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Log \(template.title)")
        }
        .padding(.vertical, 8)
        .frame(minHeight: 54)
        Divider()
      }
    }
  }

  private func money(_ value: Double) -> String {
    MoneyFormatter.string(value, currencyCode: currencyCode)
  }

  /// How many finished months stayed within plan. Nil before the first month
  /// has finished: "0 of 0" says nothing.
  static func planMonthsText(_ discipline: BudgetDisciplineSummaryWire) -> String? {
    switch discipline.evaluatedMonths {
    case ...0: nil
    case 1: String(localized: "Within plan in \(discipline.compliantMonths) of 1 month")
    default: String(localized: "Within plan in \(discipline.compliantMonths) of \(discipline.evaluatedMonths) months")
    }
  }
}
