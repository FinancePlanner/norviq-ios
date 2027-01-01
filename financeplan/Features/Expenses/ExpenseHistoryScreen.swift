import StockPlanShared
import SwiftUI

/// Every expense of every month, newest first. Tapping one edits it, swiping
/// deletes it.
struct ExpenseHistoryScreen: View {
  let viewModel: BudgetPlannerViewModel

  @State private var search = ""
  @State private var pillar: BudgetPillar?
  @State private var activityToEdit: BudgetActivity?
  @State private var activityToDelete: BudgetActivity?

  private var filtered: [BudgetActivity] {
    viewModel.activities.filter { activity in
      (search.isEmpty || activity.title.localizedStandardContains(search)) && (pillar == nil || activity.pillar == pillar)
    }
  }

  var body: some View {
    List {
      ForEach(filtered) { activity in
        ExpenseRow(
          activity: activity,
          currencyCode: viewModel.currencyCode(for: activity),
          detail: activity.occurredOn.formatted(.dateTime.day().month().year()),
          onEdit: { activityToEdit = activity },
          onDelete: { activityToDelete = activity }
        )
        .listRowBackground(AppTheme.Colors.cardBackground)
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
    .modifier(ExpenseEditing(
      viewModel: viewModel, activityToEdit: $activityToEdit, activityToDelete: $activityToDelete))
  }
}
