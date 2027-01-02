import StockPlanShared
import SwiftUI

/// One expense, on Budget and in the spending log. A tap edits it; the swipe
/// (in a `List` only), the menu and the VoiceOver actions also delete it.
struct ExpenseRow: View {
  let activity: BudgetActivity
  let currencyCode: String?
  /// Under the title: the date, and what else the screen wants to say.
  let detail: String
  let onEdit: () -> Void
  /// Called after the person has confirmed.
  let onDelete: () -> Void
  /// Part of the tap area. A `List` has its own.
  var verticalPadding: CGFloat = 0

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var isConfirmingDelete = false

  var body: some View {
    // At the largest text sizes the amount gets a line of its own.
    let titleLayout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

    Button(action: onEdit) {
      VStack(alignment: .leading, spacing: 4) {
        titleLayout {
          Text(verbatim: activity.title)
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(verbatim: MoneyFormatter.string(activity.amount, currencyCode: currencyCode))
            .monospacedDigit()
            .lineLimit(1)
            .layoutPriority(1)
        }
        .typography(.small, weight: .medium)
        .foregroundStyle(AppTheme.Colors.foreground)

        Text(verbatim: detail)
          .typography(.caption)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .multilineTextAlignment(.leading)
      .padding(.vertical, verticalPadding)
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("spendingLog.row")
    .accessibilityAction(named: Text("Edit"), onEdit)
    .accessibilityAction(named: Text("Delete")) { isConfirmingDelete = true }
    .contextMenu {
      Button("Edit", systemImage: "pencil", action: onEdit)
      Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
    }
    // No destructive role: it would take the row away before the confirmation.
    .swipeActions(edge: .trailing) {
      Button("Delete", systemImage: "trash") { isConfirmingDelete = true }
        .tint(AppTheme.Colors.danger)
        .accessibilityIdentifier("spendingLog.delete")
    }
    // On the row, because iOS 26 shows the dialog as a bubble pointing at its view.
    // The largest text sizes only leave room for a short question.
    .confirmationDialog(
      "Delete expense?",
      isPresented: $isConfirmingDelete,
      titleVisibility: dynamicTypeSize.isAccessibilitySize ? .hidden : .visible
    ) {
      Button("Delete", role: .destructive, action: onDelete)
    } message: {
      if dynamicTypeSize.isAccessibilitySize {
        Text("Remove \(activity.title)?")
      } else {
        Text("Remove \(activity.title) from \(activity.occurredOn.formatted(.dateTime.month(.wide).year())).")
      }
    }
  }
}

/// The edit sheet, the deletion and its error, for a screen that lists expenses.
struct ExpenseEditing: ViewModifier {
  let viewModel: BudgetPlannerViewModel
  @Binding var activityToEdit: BudgetActivity?
  /// Set to delete one; the modifier sets it back to nil.
  @Binding var activityToDelete: BudgetActivity?

  @State private var deleteErrorMessage: String?
  @State private var destructiveFeedbackTrigger = 0

  private var deleteErrorBinding: Binding<Bool> {
    Binding(
      get: { deleteErrorMessage != nil },
      set: { if !$0 { deleteErrorMessage = nil } }
    )
  }

  func body(content: Content) -> some View {
    content
      .sheet(item: $activityToEdit, content: editSheet)
      .onChange(of: activityToDelete) { _, activity in
        guard let activity else { return }
        activityToDelete = nil
        destructiveFeedbackTrigger += 1
        delete(activity)
      }
      .alert("Something went wrong", isPresented: deleteErrorBinding, presenting: deleteErrorMessage) { _ in
        Button("OK", role: .cancel) {}
      } message: { message in
        Text(message)
      }
      .appSensoryFeedback(destructive: destructiveFeedbackTrigger)
  }

  private func delete(_ activity: BudgetActivity) {
    Task {
      if await !viewModel.removeExpense(activity.id) {
        // Kept here: a later load clears the view model's message.
        deleteErrorMessage = viewModel.errorMessage
      }
    }
  }

  private func editSheet(for activity: BudgetActivity) -> some View {
    RecordSpendSheet(
      monthTitle: activity.occurredOn.formatted(.dateTime.month(.wide).year()),
      selectedMonthStart: activity.occurredOn,
      editingActivity: activity,
      initialPillar: activity.pillar,
      availablePillars: viewModel.selectedMonthPillars,
      planItems: { viewModel.snapshot(for: $0)?.items ?? [] },
      availableCategories: viewModel.categories,
      budget: viewModel
    ) { draft in
      await viewModel.updateExpenseAndWait(expenseID: activity.id, draft)
    }
  }
}
