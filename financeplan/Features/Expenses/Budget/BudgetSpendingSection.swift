import StockPlanShared
import SwiftUI

/// The month's spending: search, categories and the newest expenses. "See all"
/// opens the log of every month.
struct BudgetSpendingSection: View {
  let viewModel: BudgetPlannerViewModel

  @State private var filter = SpendingFilter()
  @State private var activityToEdit: BudgetActivity?
  @State private var activityToDelete: BudgetActivity?

  private static let shortList = 8

  private var names: SpendingCategoryNames { SpendingCategoryNames(viewModel.categories) }

  var body: some View {
    let month = viewModel.selectedMonthActivities
    let names = names
    let found = month.filter { filter.matches($0, in: names) }

    VStack(alignment: .leading, spacing: 0) {
      BudgetSectionHeader(title: "Spending") {
        NavigationLink {
          ExpenseHistoryScreen(viewModel: viewModel)
        } label: {
          Text("See all").budgetLinkArea()
        }
        .accessibilityIdentifier("expenses.spendingLogLink")
      }

      if month.isEmpty {
        Text("No spending logged this month.")
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .padding(.vertical, 4)
      } else {
        searchField
        chips(names.chips(for: month))
        if found.isEmpty {
          Text("No spending matches.")
            .typography(.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.vertical, 16)
        }
        // A search shows everything it finds; without one the list stays short.
        ForEach(filter == SpendingFilter() ? Array(found.prefix(Self.shortList)) : found) { activity in
          ExpenseRow(
            activity: activity,
            currencyCode: viewModel.currencyCode(for: activity),
            detail: Self.detail(
              activity, category: names.title(for: activity), currencyCode: viewModel.currencyCode(for: activity)),
            onEdit: { activityToEdit = activity },
            onDelete: { activityToDelete = activity },
            verticalPadding: 8
          )
          Divider()
        }
      }
    }
    .modifier(ExpenseEditing(
      viewModel: viewModel, activityToEdit: $activityToEdit, activityToDelete: $activityToDelete))
    .onChange(of: viewModel.selectedMonthStart) {
      filter.startMonth(with: viewModel.selectedMonthActivities, names: self.names)
    }
    // The last expense of the category, or the category itself, deleted.
    .onChange(of: month) { keepCategory() }
    .onChange(of: viewModel.categories) { keepCategory() }
  }

  private func keepCategory() {
    filter.keepCategory(presentIn: viewModel.selectedMonthActivities, names: names)
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(AppTheme.Colors.tertiaryText)
        .accessibilityHidden(true)
      TextField("Search spending", text: $filter.search)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .accessibilityIdentifier("expenses.spendingSearch")
      if !filter.search.isEmpty {
        Button { filter.search = "" } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(AppTheme.Colors.tertiaryText)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.trailing, -12)
        .accessibilityLabel("Clear search")
      }
    }
    .typography(.small)
    .padding(.horizontal, 12)
    .frame(minHeight: 44)
    .background(AppTheme.Colors.tertiaryFill, in: .rect(cornerRadius: AppTheme.Radius.control))
  }

  private func chips(_ categories: [(key: String, title: String)]) -> some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        chip(String(localized: "All"), key: nil)
        ForEach(categories, id: \.key) { chip($0.title, key: $0.key) }
      }
      .padding(.horizontal, 16)
    }
    .scrollIndicators(.hidden)
    .padding(.horizontal, -16)
    .padding(.top, 6)
  }

  private func chip(_ title: String, key: String?) -> some View {
    let isOn = filter.categoryKey == key
    return Button { filter.categoryKey = key } label: {
      Text(verbatim: title)
        .typography(.nano, weight: .medium)
        .foregroundStyle(isOn ? AppTheme.Colors.pageBackground : AppTheme.Colors.foreground)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isOn ? AppTheme.Colors.foreground : AppTheme.Colors.tertiaryFill, in: .capsule)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }

  /// "12 Dec · Groceries", and for a shared expense the user's part of it.
  static func detail(_ activity: BudgetActivity, category: String, currencyCode: String?) -> String {
    var parts = [activity.occurredOn.formatted(.dateTime.day().month(.abbreviated)), category]
    if activity.splitMode == .shared {
      let part = MoneyFormatter.string(activity.myAmount, currencyCode: currencyCode)
      parts.append(String(localized: "Shared, your part \(part)"))
    }
    return parts.joined(separator: " · ")
  }
}
