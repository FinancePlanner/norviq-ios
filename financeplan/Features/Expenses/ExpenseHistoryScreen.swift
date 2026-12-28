import StockPlanShared
import SwiftUI

/// Every expense of every month, newest first. Tapping one edits it, swiping
/// deletes it.
struct ExpenseHistoryScreen: View {
  let viewModel: BudgetPlannerViewModel

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var search = ""
  @State private var pillar: BudgetPillar?
  @State private var activityToEdit: BudgetActivity?
  @State private var activityToDelete: BudgetActivity?
  @State private var deleteErrorMessage: String?
  @State private var destructiveFeedbackTrigger = 0

  private var filtered: [BudgetActivity] {
    viewModel.activities.filter { activity in
      (search.isEmpty || activity.title.localizedStandardContains(search)) && (pillar == nil || activity.pillar == pillar)
    }
  }

  private var deleteErrorBinding: Binding<Bool> {
    Binding(
      get: { deleteErrorMessage != nil },
      set: { if !$0 { deleteErrorMessage = nil } }
    )
  }

  private func deleteBinding(for activity: BudgetActivity) -> Binding<Bool> {
    Binding(
      get: { activityToDelete?.id == activity.id },
      set: { if !$0 { activityToDelete = nil } }
    )
  }

  var body: some View {
    List {
      ForEach(filtered) { activity in
        row(activity)
      }
    }
    .vigilListChrome()
    .navigationTitle("Spending log")
    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search expenses")
    .toolbar {
      Menu("Filter", systemImage: "line.3.horizontal.decrease.circle") {
        Button("All categories") { pillar = nil }
        ForEach(BudgetPillar.allCases, id: \.rawValue) { value in Button(value.title) { pillar = value } }
      }
    }
    .overlay {
      if viewModel.activities.isEmpty {
        ContentUnavailableView("No expenses logged yet", systemImage: "cart")
      } else if filtered.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
    .sheet(item: $activityToEdit) { activity in
      editSheet(for: activity)
    }
    .alert("Something went wrong", isPresented: deleteErrorBinding, presenting: deleteErrorMessage) { _ in
      Button("OK", role: .cancel) {}
    } message: { message in
      Text(message)
    }
    .appSensoryFeedback(destructive: destructiveFeedbackTrigger)
  }

  private func row(_ activity: BudgetActivity) -> some View {
    // At the largest text sizes the amount gets a line of its own.
    let titleLayout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

    return Button { activityToEdit = activity } label: {
      VStack(alignment: .leading, spacing: 4) {
        titleLayout {
          Text(activity.title)
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(verbatim: MoneyFormatter.string(activity.amount, currencyCode: viewModel.budgetCurrencyCode))
            .monospacedDigit()
        }
        .typography(.body)
        .foregroundStyle(AppTheme.Colors.foreground)

        Text(activity.occurredOn, format: .dateTime.day().month().year())
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .listRowBackground(AppTheme.Colors.cardBackground)
    .accessibilityIdentifier("spendingLog.row")
    .accessibilityAction(named: Text("Edit")) { activityToEdit = activity }
    .accessibilityAction(named: Text("Delete")) { activityToDelete = activity }
    // No destructive role: it would take the row away before the confirmation.
    .swipeActions(edge: .trailing) {
      Button("Delete", systemImage: "trash") { activityToDelete = activity }
        .tint(AppTheme.Colors.danger)
        .accessibilityIdentifier("spendingLog.delete")
    }
    // On the row, because iOS 26 shows the dialog as a bubble pointing at its view.
    // The largest text sizes only leave room for a short question.
    .confirmationDialog(
      "Delete expense?",
      isPresented: deleteBinding(for: activity),
      titleVisibility: dynamicTypeSize.isAccessibilitySize ? .hidden : .visible
    ) {
      Button("Delete", role: .destructive) {
        destructiveFeedbackTrigger += 1
        delete(activity)
      }
    } message: {
      if dynamicTypeSize.isAccessibilitySize {
        Text("Remove \(activity.title)?")
      } else {
        Text("Remove \(activity.title) from \(monthTitle(of: activity)).")
      }
    }
  }

  private func delete(_ activity: BudgetActivity) {
    Task {
      if await !viewModel.removeExpense(activity.id) {
        // Kept here: a later load clears the view model's message.
        deleteErrorMessage = viewModel.errorMessage
      }
    }
  }

  /// The log lists every month, so the form gets the plan of the expense's own
  /// month rather than of the one selected in the planner.
  private func editSheet(for activity: BudgetActivity) -> some View {
    RecordSpendSheet(
      monthTitle: monthTitle(of: activity),
      selectedMonthStart: activity.occurredOn,
      editingActivity: activity,
      initialPillar: activity.pillar,
      availablePillars: viewModel.selectedMonthPillars,
      availableItems: viewModel.snapshot(for: activity.occurredOn)?.items ?? [],
      availableCategories: viewModel.categories,
      budget: viewModel
    ) { draft in
      await viewModel.updateExpenseAndWait(expenseID: activity.id, draft)
    }
  }

  private func monthTitle(of activity: BudgetActivity) -> String {
    activity.occurredOn.formatted(.dateTime.month(.wide).year())
  }
}
