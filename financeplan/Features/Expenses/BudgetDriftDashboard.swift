import Factory
import Observation
import StockPlanShared
import SwiftUI

@Observable @MainActor
final class BudgetDriftViewModel {
  nonisolated deinit {}

  private(set) var dashboard: BudgetDriftDashboardWire?
  private(set) var capacity: SpendToUnitsCapacityWire?
  var dcaSymbolDraft = ""
  private(set) var discipline: BudgetDisciplineSummaryWire?
  private(set) var history: [BudgetReallocationEventWire] = []
  private(set) var preview: BudgetReallocationPreviewWire?
  private(set) var financialGoals: [BudgetFinancialGoalWire] = []
  private(set) var portfolioLists: [BudgetPortfolioListWire] = []
  private(set) var isLoading = false
  private(set) var isCommitting = false
  private(set) var isSavingPolicy = false
  private var includesProData = false
  var adjustments: [String: Double] = [:]
  var categoryAlertThreshold = 15.0
  var totalAlertThreshold = 10.0
  var alertsEnabled = true
  var alertOnUnbudgeted = true
  var selectedFinancialGoalID: String? {
    didSet {
      guard let selectedFinancialGoalID,
            let goal = financialGoals.first(where: { $0.id == selectedFinancialGoalID })
      else { return }
      selectedPortfolioListID = goal.portfolioListId
    }
  }
  var selectedPortfolioListID: String?
  var errorMessage: String?
  var isShowingError: Bool {
    get { errorMessage != nil }
    set { if !newValue { errorMessage = nil } }
  }

  private let service: any ExpensesServicing

  init(
    service: any ExpensesServicing = Container.shared.expensesService(),
    dashboard: BudgetDriftDashboardWire? = nil
  ) {
    self.service = service
    self.dashboard = dashboard
  }

  func load(snapshotID: String, includePro: Bool) async {
    includesProData = includePro
    isLoading = true
    errorMessage = nil
    do {
      async let drift = service.getBudgetDrift(snapshotId: snapshotID)
      async let score = service.getBudgetDiscipline(months: 6)
      async let units = service.getDcaCapacity()
      dashboard = try await drift
      discipline = try await score
      if let loaded = try? await units {
        capacity = loaded
        dcaSymbolDraft = loaded.symbol
      }
      seedSuggestedAdjustments()
      history = includePro ? (try? await service.getBudgetReallocationHistory()) ?? [] : []
      if let snapshots = try? await service.getSnapshots(year: nil, month: nil),
         let snapshot = snapshots.first(where: { $0.id == snapshotID }) {
        categoryAlertThreshold = snapshot.categoryDriftThreshold
        totalAlertThreshold = snapshot.totalDriftThreshold
        alertsEnabled = snapshot.alertsEnabled
        alertOnUnbudgeted = snapshot.alertOnUnbudgeted
      }
      if includePro {
        financialGoals = (try? await service.getBudgetFinancialGoals()) ?? []
        portfolioLists = (try? await service.getBudgetPortfolioLists()) ?? []
      } else {
        financialGoals = []
        portfolioLists = []
      }
    } catch {
      errorMessage = error.localizedDescription
    }
    isLoading = false
  }

  func saveDcaSymbol() async {
    let symbol = dcaSymbolDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !symbol.isEmpty else { return }
    do {
      let updated = try await service.updateDcaCapacity(symbol: symbol)
      capacity = updated
      dcaSymbolDraft = updated.symbol
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  var eligibleCategories: [BudgetCategoryDriftWire] {
    dashboard?.categories.filter {
      $0.allocationKind == .expense && $0.reallocationEligible && $0.level == .red && $0.targetAmount > 0
    } ?? []
  }

  var selectedTotal: Double { adjustments.values.reduce(0, +) }
  var annualImpact: Double { selectedTotal * 12 }

  func maximum(for category: BudgetCategoryDriftWire) -> Double {
    min(max(category.driftAmount, 0), category.targetAmount)
  }

  func refreshPreview() async {
    guard let request = makePreviewRequest() else { preview = nil; return }
    do { preview = try await service.previewBudgetReallocation(request) }
    catch { errorMessage = error.localizedDescription }
  }

  @discardableResult
  func commit() async -> Bool {
    guard let dashboard else { return false }
    guard let request = makePreviewRequest() else { return false }
    isCommitting = true
    defer { isCommitting = false }
    do {
      _ = try await service.commitBudgetReallocation(
        BudgetReallocationCommitRequestWire(requestId: UUID().uuidString, preview: request)
      )
      await load(snapshotID: dashboard.snapshotId, includePro: true)
      return true
    } catch {
      errorMessage = error.localizedDescription
      if (error as? ExpensesHTTPClient.Error)?.statusCode == 409 {
        await load(snapshotID: dashboard.snapshotId, includePro: true)
      }
      return false
    }
  }

  func makePreviewRequest() -> BudgetReallocationPreviewRequestWire? {
    guard let dashboard else { return nil }
    let selectedAdjustments = adjustments.compactMap { id, value in
      value > 0 ? BudgetReallocationAdjustmentWire(planItemId: id, amount: value) : nil
    }
    guard !selectedAdjustments.isEmpty else { return nil }
    return BudgetReallocationPreviewRequestWire(
      snapshotId: dashboard.snapshotId,
      expectedRevision: dashboard.revision,
      adjustments: selectedAdjustments,
      financialGoalId: selectedFinancialGoalID,
      portfolioListId: selectedPortfolioListID
    )
  }

  @discardableResult
  func saveAlertPolicy() async -> Bool {
    guard let dashboard else { return false }
    guard categoryAlertThreshold.isFinite, totalAlertThreshold.isFinite,
          (0 ... 1_000).contains(categoryAlertThreshold), (0 ... 1_000).contains(totalAlertThreshold)
    else {
      errorMessage = "Enter alert thresholds between 0 and 1000 percent."
      return false
    }
    isSavingPolicy = true
    defer { isSavingPolicy = false }
    do {
      _ = try await service.updateBudgetAlertPolicy(
        snapshotId: dashboard.snapshotId,
        policy: BudgetAlertPolicy(
          categoryThreshold: categoryAlertThreshold,
          totalThreshold: totalAlertThreshold,
          alertsEnabled: alertsEnabled,
          alertOnUnbudgeted: alertOnUnbudgeted
        )
      )
      await load(snapshotID: dashboard.snapshotId, includePro: includesProData)
      return true
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }

  private func seedSuggestedAdjustments() {
    adjustments = Dictionary(uniqueKeysWithValues: eligibleCategories.map { ($0.id, maximum(for: $0)) })
  }
}

struct BudgetReallocationSimulatorSheet: View {
  @Bindable var viewModel: BudgetDriftViewModel
  let onCommitted: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          if viewModel.eligibleCategories.isEmpty {
            ContentUnavailableView("No reallocation needed", systemImage: "checkmark.circle", description: Text("No eligible category is beyond its alert threshold."))
          } else {
            ForEach(viewModel.eligibleCategories) { category in
              VStack(alignment: .leading, spacing: 10) {
                HStack { Text(category.title); Spacer(); Text(verbatim: MoneyFormatter.string(viewModel.adjustments[category.id, default: 0], currencyCode: viewModel.dashboard?.currencyCode)).monospacedDigit() }
                Slider(value: adjustmentBinding(category), in: 0 ... max(viewModel.maximum(for: category), 0.01), step: 1)
                  .accessibilityLabel("Reduce \(category.title) next month")
              }
            }
          }
        } header: { Text("Next-month adjustments") }
          footer: { Text("These changes update budget targets and forecasts only. Norviq never transfers money or places trades.") }

        Section("Impact") {
          LabeledContent("Added monthly investment", value: MoneyFormatter.string(viewModel.selectedTotal, currencyCode: viewModel.dashboard?.currencyCode))
          LabeledContent("Estimated annual runway", value: MoneyFormatter.string(viewModel.annualImpact, currencyCode: viewModel.dashboard?.currencyCode))
          if let preview = viewModel.preview {
            LabeledContent("Effective month", value: preview.effectiveMonth)
            ForEach(preview.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
          }
        }

        if !viewModel.financialGoals.isEmpty || !viewModel.portfolioLists.isEmpty {
          Section {
            Picker("Portfolio", selection: $viewModel.selectedPortfolioListID) {
              Text("General Investments bucket").tag(String?.none)
              ForEach(viewModel.portfolioLists) { portfolio in
                Text(portfolio.name).tag(String?.some(portfolio.id))
              }
            }
            Picker("Financial goal", selection: $viewModel.selectedFinancialGoalID) {
              Text("No linked goal").tag(String?.none)
              ForEach(viewModel.financialGoals) { goal in
                Text(goal.name).tag(String?.some(goal.id))
              }
            }
          } header: {
            Text("Investment destination")
          } footer: {
            Text("Selecting a goal also routes the contribution forecast to that goal’s portfolio.")
          }
        }
      }
      .navigationTitle("Reallocation plan")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Commit") {
            Task { if await viewModel.commit() { onCommitted(); dismiss() } }
          }
          .disabled(viewModel.selectedTotal <= 0 || viewModel.isCommitting)
        }
      }
      .task(id: "\(viewModel.selectedTotal)-\(viewModel.selectedFinancialGoalID ?? "")-\(viewModel.selectedPortfolioListID ?? "")") { await viewModel.refreshPreview() }
      .alert("Could not update budget", isPresented: $viewModel.isShowingError) {
        Button("OK", role: .cancel) { viewModel.errorMessage = nil }
      } message: { Text(viewModel.errorMessage ?? "Please try again.") }
    }
  }

  private func adjustmentBinding(_ category: BudgetCategoryDriftWire) -> Binding<Double> {
    Binding(get: { viewModel.adjustments[category.id, default: 0] }, set: { viewModel.adjustments[category.id] = $0 })
  }
}

struct BudgetAlertPolicySheet: View {
  @Bindable var viewModel: BudgetDriftViewModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Category threshold", value: $viewModel.categoryAlertThreshold, format: .number)
            .keyboardType(.decimalPad)
          TextField("Total budget threshold", value: $viewModel.totalAlertThreshold, format: .number)
            .keyboardType(.decimalPad)
        } header: {
          Text("Drift thresholds")
        } footer: {
          Text("Thresholds are percentages above each category target and the total monthly plan.")
        }
        Section("Notifications") {
          Toggle("Enable drift alerts", isOn: $viewModel.alertsEnabled)
          Toggle("Alert on unbudgeted spending", isOn: $viewModel.alertOnUnbudgeted)
        }
      }
      .navigationTitle("Budget alerts")
      .navigationBarTitleDisplayMode(.inline)
      .hideKeyboardButton()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { if await viewModel.saveAlertPolicy() { dismiss() } } }
            .disabled(viewModel.isSavingPolicy)
        }
      }
      .alert("Could not save alert policy", isPresented: $viewModel.isShowingError) {
        Button("OK", role: .cancel) { viewModel.errorMessage = nil }
      } message: { Text(viewModel.errorMessage ?? "Please try again.") }
    }
  }
}
