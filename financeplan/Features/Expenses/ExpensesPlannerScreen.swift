import Charts
import SwiftUI
import StockPlanShared
import Factory

struct ExpensesPlannerScreen: View {
  @Bindable var viewModel: BudgetPlannerViewModel

  @Environment(\.colorScheme) private var colorScheme
  @Environment(GuidedStartCoordinator.self) private var guided: GuidedStartCoordinator?
  @InjectedObservable(\Container.billingManager) private var billingManager
  @State private var isSalaryEditorPresented = false
  @State private var isTargetEditorPresented = false
  @State private var recordSpendEntry: RecordSpendEntry?
  @State private var isReceiptBatchPresented = false
  @State private var isPartnerEditorPresented = false
  @State private var isRecurringManagerPresented = false
  @State private var recurringTemplateToLog: RecurringTemplateResponse?
  @State private var isShowingFinancingPlanner = false
  @State private var itemDraft: BudgetPlanItemDraft?
  @State private var presentedPlanItemDraft: BudgetPlanItemDraft?
  @State private var didSavePresentedPlanItemDraft = false
  @State private var itemToDelete: BudgetPlanItem?
  @State private var recordSpendInitialPillar: BudgetPillar = .fundamentals
  @State private var destructiveFeedbackTrigger = 0
  @State private var isPaywallPresented = false
  @State private var isSpreadsheetImportPresented = false
  @State private var driftViewModel = BudgetDriftViewModel()
  @State private var isReallocationPresented = false
  @State private var isAlertPolicyPresented = false

  private var isShowingLoadingState: Bool {
    viewModel.isLoading && viewModel.monthlySnapshots.isEmpty
  }

  private var loadErrorMessage: String? {
    guard viewModel.monthlySnapshots.isEmpty else { return nil }
    return viewModel.errorMessage
  }

  private var shouldShowEmptyState: Bool {
    !viewModel.isLoading && viewModel.monthlySnapshots.isEmpty
  }

  private var itemDeleteBinding: Binding<Bool> {
    Binding(
      get: { itemToDelete != nil },
      set: { if !$0 { itemToDelete = nil } }
    )
  }

  var body: some View {
    NavigationStack {
      Group {
        if isShowingLoadingState {
          ExpensesSkeletonView()
        } else if let loadErrorMessage {
          ErrorRetryView(message: loadErrorMessage, onRetry: retryLoad)
        } else if shouldShowEmptyState {
          EmptyStateView(
            icon: "chart.bar.doc.horizontal",
            title: "No budget posted",
            message: "Set your first monthly budget. Start here.",
            ctaLabel: "Add Budget",
            onCTA: presentSalaryEditor,
            usesBrandIcon: true
          )
          .guidedTarget(.budgetSalary, in: .expenses)
        } else {
          ScrollView {
            VStack(spacing: 24) {
              VigilPageHeader(
                watch: .spendingDCA,
                title: "Budget",
                subtitle: LocalizedStringKey(viewModel.selectedMonthDisplayTitle)
              )
              .padding(.horizontal, 16)
              .padding(.top, 4)

              VigilExpensesCommandDeck(
                activities: viewModel.commandDeckActivities,
                currencyCode: viewModel.budgetCurrencyCode
              )
              .padding(.horizontal, 16)

              MonthPickerHeader(
                selectedMonth: selectedMonthBinding,
                availableMonths: viewModel.availableMonths
              )
              .padding(.horizontal, 16)
              .padding(.top, 8)
          
              ExpensesCircularOverviewCard(
                leftAmount: viewModel.selectedMonthLeftAfterSpending,
                totalAmount: viewModel.selectedMonthSnapshot?.netSalary ?? 0,
                currencyCode: viewModel.budgetCurrencyCode
              )
              .padding(.top, 10)

              BudgetDriftDashboardCard(
                viewModel: driftViewModel,
                isPro: billingManager.isPro,
                onOpenSimulator: { isReallocationPresented = true },
                onOpenPolicy: { isAlertPolicyPresented = true },
                onOpenPaywall: { isPaywallPresented = true }
              )
              .padding(.horizontal, 16)

              NavigationLink {
                ExpenseHistoryScreen(viewModel: viewModel)
              } label: {
                Label {
                  VStack(alignment: .leading, spacing: 2) {
                    Text("Spending log")
                    Text("Search, edit or delete")
                      .typography(.caption)
                      .foregroundStyle(AppTheme.Colors.secondaryText)
                  }
                  .multilineTextAlignment(.leading)
                } icon: {
                  Image(systemName: "list.bullet.rectangle")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
              .accessibilityIdentifier("expenses.spendingLogLink")
              .buttonStyle(.bordered)
              .padding(.horizontal, 16)
            
                MonthlyPlanItemsCard(
                  monthTitle: viewModel.selectedMonthDisplayTitle,
                  currencyCode: viewModel.budgetCurrencyCode,
                  items: (viewModel.selectedMonthSnapshot?.items ?? []).sorted(by: planItemSortOrder),
                  recurringTemplates: viewModel.recurringTemplates,
                  onAdd: { presentNewPlanItemDraft(pillar: .fundamentals) },
                  onEdit: { item in presentExistingPlanItemDraft(item) },
                  onDelete: { item in itemToDelete = item },
                  onUpdateAmount: { item, amount in
                    viewModel.addOrUpdatePlanItem(
                      BudgetPlanItemDraft(
                        itemID: item.id,
                        title: item.title,
                        plannedAmount: amount,
                        pillar: item.pillar,
                        categoryId: item.categoryId,
                        splitMode: item.splitMode,
                        userSharePercent: item.userSharePercent
                      )
                    )
                  },
                  onLogRecurring: { template in recurringTemplateToLog = template },
                  onManageRecurring: {
                    if billingManager.isPro {
                      isRecurringManagerPresented = true
                    } else {
                      isPaywallPresented = true
                    }
                  }
                )
                .padding(.horizontal, 16)

                FinancingCommitmentsCard { isShowingFinancingPlanner = true }
                  .padding(.horizontal, 16)

              if (viewModel.selectedMonthSnapshot?.netSalary ?? 0) <= 0 {
                GlassCard(cornerRadius: 18) {
                  HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                      .foregroundStyle(AppTheme.Colors.warning)

                    VStack(alignment: .leading, spacing: 6) {
                      Text("Set your monthly budget")
                        .typography(.small, weight: .semibold)
                      Text(viewModel.selectedMonthSnapshot == nil
                        ? "No budget plan for \(viewModel.selectedMonthDisplayTitle). Create one or select a different month from the title menu."
                        : "Your monthly budget is currently 0. Add salary and side income so spending insights can calculate correctly.")
                        .typography(.nano)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(viewModel.selectedMonthSnapshot == nil ? "Create" : "Set") {
                      isSalaryEditorPresented = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .guidedTarget(.budgetSalary, in: .expenses)
                  }
                }
                .padding(.horizontal, 16)
              }
            }
          }
        }
      }
      .refreshable { await viewModel.load(force: true) }
      .task { await viewModel.load() }
      .vigilScreenBackground()
      .vigilNavigationTitle("Budget")
      .qScope(.expenses)
      .vigilInlineNavigationBar()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          financingPlannerButton
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          toolbarActions
        }
      }
      .sheet(isPresented: $isSalaryEditorPresented, onDismiss: { guided?.noteUserAction(.setBudget) }, content: salaryEditorSheet)
      .sheet(isPresented: $isTargetEditorPresented, content: targetEditorSheet)
      .sheet(item: $itemDraft, onDismiss: handlePlanItemDismiss) { draft in
        planItemEditorSheet(for: draft)
      }
      .sheet(item: $recordSpendEntry, onDismiss: resetRecordSpendInitialPillar, content: recordSpendSheet)
      .sheet(isPresented: $isReceiptBatchPresented) {
        ReceiptBatchImportSheet(
          budget: viewModel, pillars: viewModel.selectedMonthPillars, categories: viewModel.categories
        ) {
          // force: the expenses were written server-side by the import
          // endpoint, so a cached month would not show them.
          await viewModel.load(force: true)
        }
      }
      .sheet(isPresented: $isPartnerEditorPresented, content: householdPartnerSheet)
      .sheet(isPresented: $isSpreadsheetImportPresented) {
        // force: the imported rows are already on the server, so a cached load
        // would show the planner unchanged right after an import.
        SpreadsheetImportFlow(onImported: { Task { await viewModel.load(force: true) } })
      }
      .sheet(item: $recurringTemplateToLog) { template in
        recurringTemplateSheet(for: template)
      }
      .sheet(isPresented: $isShowingFinancingPlanner) {
        FinancingPlannerScreen()
      }
      .sheet(isPresented: $isRecurringManagerPresented, content: recurringManagerSheet)
      .sheet(isPresented: $isPaywallPresented) {
        PaywallView(billingManager: billingManager)
      }
      .sheet(isPresented: $isReallocationPresented) {
        BudgetReallocationSimulatorSheet(viewModel: driftViewModel) {
          Task { await viewModel.load(force: true) }
        }
      }
      .sheet(isPresented: $isAlertPolicyPresented) {
        BudgetAlertPolicySheet(viewModel: driftViewModel)
      }
      .task(id: viewModel.selectedMonthSnapshot?.id) {
        guard let id = viewModel.selectedMonthSnapshot?.id.uuidString else { return }
        await driftViewModel.load(snapshotID: id, includePro: billingManager.isPro)
      }
      .confirmationDialog(
        "Delete planned item?",
        isPresented: itemDeleteBinding,
        presenting: itemToDelete
      ) { item in
        Button("Delete", role: .destructive) {
          deletePlannedItem(item)
        }
      } message: { item in
        Text("Remove \(item.title) from the \(item.pillar.title) plan for \(viewModel.selectedMonthDisplayTitle).")
      }
    }
    .appSensoryFeedback(destructive: destructiveFeedbackTrigger)
  }

  private var categoryDetailsNavLabel: some View {
    HStack {
      Image(systemName: "square.grid.2x2.fill")
        .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
      Text("Budget Category Details")
        .font(.headline)
        .foregroundStyle(.primary)
      Spacer()
      Image(systemName: "chevron.right")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
    }
    .padding()
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(.rect(cornerRadius: 16))
    .overlay(
      RoundedRectangle(cornerRadius: 16)
        .stroke(AppTheme.Colors.separator, lineWidth: 1)
    )
  }

  // Separate items, not one stack: from iOS 26 on, a stack is one piece of
  // glass, in which the button in the middle cannot be seen.
  @ViewBuilder
  private var toolbarActions: some View {
    Button(action: presentRecordSpend) {
      Image(systemName: "plus.circle")
        .typography(.small, weight: .semibold)
    }
    .buttonStyle(.borderedProminent)
    .tint(AppTheme.Colors.tint(for: colorScheme))
    .accessibilityLabel("Record spend")
    .accessibilityIdentifier("expenses.recordSpendButton")

    // No Pro check: a receipt's QR code is read for free.
    Button(action: presentReceiptScan) {
      Image(systemName: "doc.text.viewfinder")
        .typography(.small, weight: .semibold)
    }
    .accessibilityLabel("Scan receipt")
    .accessibilityIdentifier("expenses.scanReceiptButton")

    Menu {
      Button("Plan next month", systemImage: "calendar.badge.plus", action: viewModel.createNextMonthPlan)
      Button("Adjust monthly budget", systemImage: "eurosign.circle", action: presentSalaryEditor)
      Button("Adjust pillar targets", systemImage: "slider.horizontal.3", action: presentTargetEditor)
      Button("Add pillar", systemImage: "square.stack.3d.up", action: presentTargetEditor)
      Button("Record spend", systemImage: "plus.circle", action: presentRecordSpend)
      Button {
        if billingManager.isPro {
          isReceiptBatchPresented = true
        } else {
          isPaywallPresented = true
        }
      } label: {
        Label("Scan several receipts", systemImage: "doc.on.doc")
      }
      Button {
        if billingManager.isPro {
          presentPartnerEditor()
        } else {
          isPaywallPresented = true
        }
      } label: {
        Label("Household partner", systemImage: "person.2")
      }
      Button {
        if billingManager.isPro {
          isSpreadsheetImportPresented = true
        } else {
          isPaywallPresented = true
        }
      } label: {
        Label("Import spreadsheet", systemImage: "tablecells")
      }
      Divider()
      Button("Delete this month plan", systemImage: "trash", role: .destructive, action: viewModel.deleteCurrentSnapshot)
    } label: {
      Image(systemName: "ellipsis.circle")
        .typography(.small, weight: .semibold)
        .accessibilityLabel("More actions")
    }
    .accessibilityLabel("Expense actions")
  }

  private var financingPlannerButton: some View {
    Button {
      isShowingFinancingPlanner = true
    } label: {
      Label("Plan a purchase", systemImage: "calendar.badge.plus")
    }
    .accessibilityIdentifier("expenses.planFinancing")
  }

  private func errorBanner(_ message: String) -> some View {
    Text(message)
      .font(.caption)
      .foregroundStyle(.white)
      .padding()
      .background(AppTheme.Colors.danger)
      .clipShape(.rect(cornerRadius: 8))
      .padding()
  }

  private func initialLoad() async {
    await viewModel.load()
  }

  private func retryLoad() {
    Task { await viewModel.load(force: true) }
  }

  private func presentSalaryEditor() {
    isSalaryEditorPresented = true
  }

  private func presentTargetEditor() {
    isTargetEditorPresented = true
  }

  private func presentPartnerEditor() {
    isPartnerEditorPresented = true
  }

  private func presentRecordSpend() {
    recordSpendInitialPillar = viewModel.preferredInitialPillar
    recordSpendEntry = .form
  }

  private func presentReceiptScan() {
    recordSpendInitialPillar = viewModel.preferredInitialPillar
    recordSpendEntry = .scan
  }

  private func resetRecordSpendInitialPillar() {
    recordSpendInitialPillar = viewModel.preferredInitialPillar
  }

  private func handlePlanItemDismiss() {
    if !didSavePresentedPlanItemDraft, let draft = presentedPlanItemDraft {
      viewModel.cancelPlanItemDraft(draft)
    }
    didSavePresentedPlanItemDraft = false
    presentedPlanItemDraft = nil
  }

  private func deletePlannedItem(_ item: BudgetPlanItem) {
    destructiveFeedbackTrigger += 1
    viewModel.removePlanItem(item.id)
  }

  private func salaryEditorSheet() -> some View {
    NetSalaryEditorSheet(
      currentValue: viewModel.selectedMonthSnapshot?.netSalary ?? 0,
      monthTitle: viewModel.selectedMonthDisplayTitle,
      onSave: viewModel.updateNetSalary
    )
  }

  private func targetEditorSheet() -> some View {
    PillarTargetsEditorSheet(
      monthTitle: viewModel.selectedMonthDisplayTitle,
      currentShares: viewModel.selectedMonthSnapshot?.targetShares ?? [:],
      onSave: viewModel.updateTargetShares
    )
  }

  private func planItemEditorSheet(for draft: BudgetPlanItemDraft) -> some View {
    PlanItemEditorSheet(
      draft: draft,
      availablePillars: viewModel.selectedMonthPillars,
      availableCategories: viewModel.categories,
      currencyCode: viewModel.budgetCurrencyCode
    ) { updatedDraft in
      didSavePresentedPlanItemDraft = true
      viewModel.addOrUpdatePlanItem(updatedDraft)
    }
  }

  private func recordSpendSheet(for entry: RecordSpendEntry) -> some View {
    RecordSpendSheet(
      monthTitle: viewModel.selectedMonthDisplayTitle,
      selectedMonthStart: viewModel.selectedMonthStart,
      editingActivity: nil,
      initialPillar: recordSpendInitialPillar,
      availablePillars: viewModel.selectedMonthPillars,
      planItems: { viewModel.snapshot(for: $0)?.items ?? [] },
      availableCategories: viewModel.categories,
      budget: viewModel,
      defaultSharePercent: viewModel.seededUserSharePercent,
      startsScanning: entry == .scan
    ) { draft in
      await viewModel.recordExpenseAndWait(draft)
    }
  }

  private func householdPartnerSheet() -> some View {
    HouseholdPartnerEditorSheet(
      currentName: viewModel.partnerDisplayName == "Partner" ? "" : viewModel.partnerDisplayName,
      currentDefaultShare: viewModel.householdDefaultSharePercent
    ) { name, defaultShare in
      viewModel.updateHouseholdPartner(name: name, defaultSharePercent: defaultShare)
    }
  }

  private func recurringTemplateSheet(for template: RecurringTemplateResponse) -> some View {
    let draft = viewModel.draftFromRecurringTemplate(template)
    return RecordSpendSheet(
      monthTitle: viewModel.selectedMonthDisplayTitle,
      selectedMonthStart: viewModel.selectedMonthStart,
      editingActivity: nil,
      initialPillar: template.pillar,
      availablePillars: viewModel.selectedMonthPillars,
      planItems: { viewModel.snapshot(for: $0)?.items ?? [] },
      availableCategories: viewModel.categories,
      budget: viewModel,
      prefillDraft: draft,
      defaultSharePercent: viewModel.seededUserSharePercent
    ) { saveDraft in
      await viewModel.recordExpenseAndWait(saveDraft)
    }
  }

  private func recurringManagerSheet() -> some View {
    RecurringTemplatesManagerSheet(
      templates: viewModel.recurringTemplates,
      availableCategories: viewModel.categories,
      availablePillars: viewModel.selectedMonthPillars,
      defaultSharePercent: viewModel.seededUserSharePercent,
      onSave: { req, id in viewModel.saveRecurringTemplate(req, templateId: id) },
      onDelete: { id in viewModel.deleteRecurringTemplate(id) }
    )
  }

  private var selectedMonthBinding: Binding<Date> {
    Binding(
      get: { viewModel.selectedMonthStart },
      set: { newValue in
        if billingManager.isPro {
          viewModel.selectMonth(newValue)
        } else {
          isPaywallPresented = true
        }
      }
    )
  }

  private func planItemSortOrder(_ a: BudgetPlanItem, _ b: BudgetPlanItem) -> Bool {
    if a.pillar == b.pillar {
      return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
    return a.pillar.rawValue < b.pillar.rawValue
  }

  private func presentNewPlanItemDraft(pillar: BudgetPillar) {
    Task {
      if let draft = await viewModel.beginPlannedItemDraft(pillar: pillar) {
        presentedPlanItemDraft = draft
        didSavePresentedPlanItemDraft = false
        itemDraft = draft
      }
    }
  }

  private func presentExistingPlanItemDraft(_ item: BudgetPlanItem) {
    let draft = BudgetPlanItemDraft(
      itemID: item.id,
      placeholderItemID: nil,
      title: item.title,
      plannedAmount: item.plannedAmount,
      pillar: item.pillar,
      categoryId: item.categoryId,
      splitMode: item.splitMode,
      userSharePercent: item.userSharePercent
    )
    presentedPlanItemDraft = draft
    didSavePresentedPlanItemDraft = false
    itemDraft = draft
  }

  private struct MissingBudgetAlert: View {
  let netSalary: Double
  let hasSnapshot: Bool
  let monthTitle: String
  @Binding var isSalaryEditorPresented: Bool

  var body: some View {
    if netSalary <= 0 {
      GlassCard(cornerRadius: 18) {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(AppTheme.Colors.warning)

          VStack(alignment: .leading, spacing: 6) {
            Text("Set your monthly budget")
              .typography(.small, weight: .semibold)
            Text(hasSnapshot
              ? "Your monthly budget is currently 0. Add salary and side income so spending insights can calculate correctly."
              : "No budget plan for \(monthTitle). Create one or select a different month from the title menu.")
              .typography(.nano)
              .foregroundStyle(.secondary)
          }

          Spacer()

          Button(hasSnapshot ? "Set" : "Create") {
            isSalaryEditorPresented = true
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
        }
      }
      .padding(.horizontal, 16)
    }
  }
  }

  private var selectedYearBinding: Binding<Int> {
    Binding(
      get: { viewModel.selectedYear },
      set: { viewModel.selectYear($0) }
    )
  }
}

private struct BudgetMetricPair: View {
  let label: String
  let value: String
  let color: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .textCase(.uppercase)
        .tracking(0.5)
      Text(value)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(color)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct PillarSummaryCard: View {
  let summary: PillarPlanningSummary
  @Environment(\.colorScheme) private var colorScheme

  private var targetAmount: Double {
    summary.targetAmount
  }

  private var plannedAmount: Double {
    summary.plannedAmount
  }

  private var actualAmount: Double {
    summary.actualAmount
  }

  private var leftAmount: Double {
    summary.availableToPlan
  }

  private var spendingPercentage: Double {
    targetAmount > 0 ? (actualAmount / targetAmount) * 100 : 0
  }

  private var progressColor: Color {
    if spendingPercentage > 100 {
      return AppTheme.Colors.danger
    } else if spendingPercentage > 80 {
      return .yellow
    } else {
      return AppTheme.Colors.success
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        HStack(alignment: .center, spacing: 12) {
          Image(systemName: summary.pillar.symbol)
            .font(.title2)
            .foregroundStyle(summary.pillar.color(for: colorScheme))
            .frame(width: 24, height: 24)

          VStack(alignment: .leading, spacing: 2) {
            Text(summary.pillar.title)
              .font(.headline)
            Text(summary.pillar.subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        Spacer()
      }
      .padding(16)

      Divider()
        .background(AppTheme.Colors.tertiaryFill)

      VStack(spacing: 12) {
        HStack(spacing: 12) {
          PillarMetricItem(
            title: "Goal",
            value: targetAmount.currency,
            color: .primary
          )
          PillarMetricItem(
            title: "Planned",
            value: plannedAmount.currency,
            color: .primary
          )
        }

        HStack(spacing: 12) {
          PillarMetricItem(
            title: "Actual",
            value: actualAmount.currency,
            color: .primary
          )
          PillarMetricItem(
            title: "Left",
            value: leftAmount.currency,
            color: leftAmount >= 0 ? AppTheme.Colors.gain : AppTheme.Colors.loss
          )
        }

        VStack(spacing: 8) {
          HStack {
            Text("\(Int(spendingPercentage))% of goal")
              .font(.caption2)
              .foregroundStyle(.secondary)
            Spacer()
          }

          GeometryReader { geo in
            ZStack(alignment: .leading) {
              RoundedRectangle(cornerRadius: 4)
                .fill(AppTheme.Colors.tertiaryFill)
                .frame(height: 8)

              RoundedRectangle(cornerRadius: 4)
                .fill(progressColor)
                .frame(
                  width: geo.size.width * CGFloat(min(spendingPercentage / 100, 1.0)),
                  height: 8
                )
            }
          }
          .frame(height: 8)
        }
      }
      .padding(16)
    }
    .background(Color(uiColor: .secondarySystemGroupedBackground))
    .clipShape(.rect(cornerRadius: 16))
    .overlay(
      RoundedRectangle(cornerRadius: 16)
        .stroke(AppTheme.Colors.separator, lineWidth: 1)
    )
  }
}

private struct PillarMetricItem: View {
  let title: String
  let value: String
  let color: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .textCase(.uppercase)
        .tracking(0.5)
      Text(value)
        .font(.headline.weight(.bold))
        .foregroundStyle(color)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(AppTheme.Colors.tertiaryFill)
    .clipShape(.rect(cornerRadius: 10))
  }
}

private struct MonthlyPlanItemsCard: View {
  let monthTitle: String
  /// The budget's currency; nil prints " —" (see `MoneyFormatter`).
  let currencyCode: String?
  let items: [BudgetPlanItem]
  let recurringTemplates: [RecurringTemplateResponse]
  let onAdd: () -> Void
  let onEdit: (BudgetPlanItem) -> Void
  let onDelete: (BudgetPlanItem) -> Void
  let onUpdateAmount: (BudgetPlanItem, Double) -> Void
  let onLogRecurring: (RecurringTemplateResponse) -> Void
  let onManageRecurring: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var editingItemID: UUID?
  @State private var editAmount = PlanItemAmountInput()
  @State private var editAmountProblem: String?
  @FocusState private var focusedItemID: UUID?
  
  private var groupedItems: [(BudgetPillar, [BudgetPlanItem])] {
    let grouped = Dictionary(grouping: items, by: { $0.pillar })
    return BudgetPillar.sortedForDisplay(grouped.keys).compactMap { pillar in
      guard let items = grouped[pillar], !items.isEmpty else { return nil }
      return (pillar, items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending })
    }
  }

  var body: some View {
    GlassCard(cornerRadius: 20) {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text("Monthly plan items")
            .typography(.label, weight: .semibold)
          Spacer()
          Text(monthTitle)
            .typography(.small)
            .foregroundStyle(.secondary)
        }

        if items.isEmpty {
          ContentUnavailableView {
            Label("No planned items", systemImage: "list.bullet.clipboard")
          } description: {
            Text("Add items to plan your monthly budget")
          } actions: {
            Button("Add First Item") {
              onAdd()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("expenses.addFirstPlanItemButton")
          }
          .padding(.vertical, 8)
          .transition(.opacity.combined(with: .scale(scale: 0.95)))
        } else {
          ForEach(groupedItems, id: \.0) { pillar, pillarItems in
            VStack(alignment: .leading, spacing: 0) {
              HStack(spacing: 8) {
                Image(systemName: pillar.symbol)
                  .typography(.small)
                  .foregroundStyle(pillar.color(for: colorScheme))
                  .frame(width: 20)
                
                Text(pillar.title.uppercased())
                  .typography(.nano, weight: .bold)
                  .foregroundStyle(.primary)
                  .tracking(0.5)
                
                Spacer()
                
                let total = pillarItems.reduce(0) { $0 + $1.plannedAmount }
                Text(verbatim: MoneyFormatter.string(total, currencyCode: currencyCode))
                  .typography(.nano, weight: .bold)
                  .foregroundStyle(.primary)
              }
              .padding(.bottom, 12)
              
              ForEach(pillarItems) { item in
                VStack(alignment: .leading, spacing: 0) {
                  HStack(alignment: .top, spacing: 12) {
                    Text("│")
                      .font(.system(.callout, design: .monospaced))
                      .foregroundStyle(pillar.color(for: colorScheme).opacity(0.4))
                      .frame(width: 20)
                    
                    VStack(alignment: .leading, spacing: 4) {
                      HStack {
                        Text(item.title)
                          .font(.subheadline.weight(.medium))
                        
                        Spacer()
                        
                        if editingItemID == item.id {
                          TextField("Amount", text: $editAmount.text)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .focused($focusedItemID, equals: item.id)
                            .onSubmit { saveInlineEdit(item) }
                            .onChange(of: editAmount.text) { editAmountProblem = nil }
                            .transition(.scale.combined(with: .opacity))
                          
                          Button("Save") { saveInlineEdit(item) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .transition(.scale.combined(with: .opacity))
                        } else {
                          Button {
                            withAnimation(AppMotion.state) {
                              startInlineEdit(item)
                            }
                          } label: {
                            Text(verbatim: MoneyFormatter.string(item.plannedAmount, currencyCode: currencyCode))
                              .font(.subheadline.weight(.semibold))
                          }
                          .buttonStyle(.bordered)
                          
                          Menu {
                            Button("Edit", systemImage: "pencil") { onEdit(item) }
                            Button("Delete", systemImage: "trash", role: .destructive) { onDelete(item) }
                          } label: {
                            Image(systemName: "ellipsis.circle")
                              .font(.body)
                              .foregroundStyle(.secondary)
                              .accessibilityLabel("More actions")
                          }
                        }
                      }

                      if editingItemID == item.id, let editAmountProblem {
                        Text(editAmountProblem)
                          .font(.footnote)
                          .foregroundStyle(AppTheme.Colors.danger)
                      }

                      HStack(spacing: 4) {
                        if item.isSubscription {
                          Image(systemName: "arrow.clockwise")
                            .font(.caption2)
                          Text("Subscription")
                            .font(.caption2)
                            .foregroundStyle(.teal)
                        } else if item.splitMode == .shared {
                          Image(systemName: "person.2.fill")
                            .font(.caption2)
                          Text("Shared • \(Int(item.userSharePercent))% yours")
                            .font(.caption2)
                        } else {
                          Text("Personal")
                            .font(.caption2)
                        }
                      }
                      .foregroundStyle(.secondary)
                    }
                  }
                  .padding(.vertical, 6)
                  .transition(.move(edge: .trailing).combined(with: .opacity))
                  
                  if item.id != pillarItems.last?.id {
                      Text("│")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(pillar.color(for: colorScheme).opacity(0.4))
                        .frame(width: 20)
                        .padding(.vertical, 4)
                  }
                }
              }
            }
            .padding(.vertical, 8)
            
            if pillar != groupedItems.last?.0 {
              Divider()
                .padding(.vertical, 8)
            }
          }
        }

        // Recurring Templates Section
        if !recurringTemplates.isEmpty {
          Divider().padding(.vertical, 4)

          HStack(spacing: 6) {
            Image(systemName: "arrow.clockwise")
              .font(.caption.weight(.bold))
              .foregroundStyle(.secondary)
            Text("RECURRING".uppercased())
              .font(.caption.weight(.bold))
              .foregroundStyle(.secondary)
              .tracking(0.5)
            Spacer()
            Button("Manage", action: onManageRecurring)
              .font(.caption)
              .foregroundStyle(.secondary)
          }

          ForEach(recurringTemplates) { template in
            HStack(spacing: 12) {
              Rectangle()
                .fill(template.pillar.color(for: colorScheme).opacity(0.6))
                .frame(width: 3)
                .clipShape(.rect(cornerRadius: 1.5))

              VStack(alignment: .leading, spacing: 2) {
                Text(template.title)
                  .font(.subheadline.weight(.semibold))
                HStack(spacing: 4) {
                  Text(template.frequency == .monthly ? "Monthly" : "Weekly")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(template.pillar.color(for: colorScheme).opacity(0.15))
                    .foregroundStyle(template.pillar.color(for: colorScheme))
                    .clipShape(Capsule())
                }
              }

              Spacer()

              Text(verbatim: MoneyFormatter.string(template.amount, currencyCode: currencyCode))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

              Button {
                onLogRecurring(template)
              } label: {
                Text("Log")
                  .font(.caption.weight(.semibold))
                  .padding(.horizontal, 10)
                  .padding(.vertical, 5)
                  .background(AppTheme.Colors.tint(for: colorScheme).opacity(0.15))
                  .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
                  .clipShape(Capsule())
              }
            }
            .padding(.vertical, 6)

            if template.id != recurringTemplates.last?.id {
              Divider().padding(.leading, 15)
            }
          }
        }

        HStack {
          Button("Add planned item", action: onAdd)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("expenses.addPlanItemButton")
          Spacer()
          Button {
            onManageRecurring()
          } label: {
            Label("Recurring", systemImage: "arrow.clockwise")
              .font(.caption)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
      }
    }
  }
  
  private func startInlineEdit(_ item: BudgetPlanItem) {
    editingItemID = item.id
    editAmount = PlanItemAmountInput(stored: item.plannedAmount)
    editAmountProblem = nil
    focusedItemID = item.id
  }
  
  private func saveInlineEdit(_ item: BudgetPlanItem) {
    guard let amount = editAmount.amount() else {
      editAmountProblem = PlanItemAmountInput.problem
      return
    }
    withAnimation(AppMotion.state) {
      editingItemID = nil
    }
    focusedItemID = nil
    if amount != item.plannedAmount {
      onUpdateAmount(item, amount)
    }
  }
}

private struct PlannerItemRow: View {
  let item: BudgetPlanItem
  let actualAmount: Double
  let onEdit: () -> Void
  let onDelete: () -> Void

  private var variance: Double {
    item.plannedAmount - actualAmount
  }

  var body: some View {
    Button {
      onEdit()
    } label: {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(item.title)
            .typography(.small, weight: .semibold)
            .foregroundStyle(.primary)
          Text(splitLabel)
            .typography(.nano)
            .foregroundStyle(.secondary)
          Text("Planned \(item.plannedAmount.currency) • Spent \(actualAmount.currency)")
            .typography(.nano)
            .foregroundStyle(.secondary)
        }

        Spacer()

        Text(variance.currency)
          .typography(.small, weight: .semibold)
          .foregroundStyle(variance >= 0 ? AppTheme.Colors.success : AppTheme.Colors.danger)
          .contentTransition(.numericText(value: variance))
          .appAnimation(AppMotion.state, value: variance)

        Menu {
          Button("Edit", systemImage: "pencil", action: onEdit)
          Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        } label: {
          Image(systemName: "ellipsis.circle")
            .font(.body)
            .foregroundStyle(.secondary)
            .accessibilityLabel("More actions")
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(PressableStyle())
    .contextMenu {
      Button("Edit", systemImage: "pencil", action: onEdit)
      Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text(item.title))
    .accessibilityValue(Text("Planned \(item.plannedAmount.currency), Spent \(actualAmount.currency)"))
  }

  private var splitLabel: String {
    switch item.splitMode {
    case .personal:
      return "Personal"
    case .shared:
      return "Shared \(Int(item.userSharePercent.rounded()))/\(Int((100 - item.userSharePercent).rounded()))"
    }
  }
}

struct NetSalaryEditorSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var value: String
  @FocusState private var isValueFocused: Bool
  @State private var successFeedbackTrigger = 0
  @State private var invalidFeedbackTrigger = 0
  @State private var validationMessage: String?

  let monthTitle: String
  let onSave: (Double) -> Void

  init(currentValue: Double, monthTitle: String, onSave: @escaping (Double) -> Void) {
    _value = State(initialValue: Self.amountText(for: currentValue))
    self.monthTitle = monthTitle
    self.onSave = onSave
  }

  static func amountText(for value: Double, locale: Locale = .current) -> String {
    MoneyInputParser.text(for: value, locale: locale)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Monthly Budget") {
          Text(monthTitle)
            .foregroundStyle(.secondary)

          TextField("Monthly budget", text: $value)
            .keyboardType(.decimalPad)
            .focused($isValueFocused)
            .accessibilityIdentifier("expenses.salaryAmountField")
            .onChange(of: value) {
              validationMessage = nil
            }

          if let validationMessage {
            Text(validationMessage)
              .font(.footnote)
              .foregroundStyle(AppTheme.Colors.danger)
              .accessibilityIdentifier("expenses.salaryValidationMessage")
          }

          Text("You can include take-home salary and extra monthly income sources.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Adjust Monthly Budget")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            guard let parsed = parseMonetaryValue(value), parsed >= 0 else {
              validationMessage = String(localized: "Enter a valid amount, like 2500 or 2500.50.")
              invalidFeedbackTrigger += 1
              return
            }
            onSave(parsed)
            successFeedbackTrigger += 1
            dismiss()
          }
          .accessibilityIdentifier("expenses.salarySaveButton")
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") { isValueFocused = false }
        }
      }
    }
    .appSensoryFeedback(success: successFeedbackTrigger, destructive: invalidFeedbackTrigger)
    .animation(.easeOut(duration: 0.2), value: validationMessage)
  }

  private func parseMonetaryValue(_ raw: String) -> Double? {
    MoneyInputParser.parse(raw)
  }
}

private struct PillarTargetsEditorSheet: View {
  @Environment(\.dismiss) private var dismiss

  let monthTitle: String
  let onSave: ([BudgetPillar: Double]) -> Void

  @State private var shares: [BudgetPillar: Double]
  @State private var newPillarName: String = ""
  @State private var validationMessage: String?
  @State private var successFeedbackTrigger = 0

  init(
    monthTitle: String,
    currentShares: [BudgetPillar: Double],
    onSave: @escaping ([BudgetPillar: Double]) -> Void
  ) {
    self.monthTitle = monthTitle
    self.onSave = onSave
    var normalizedShares = currentShares
    for pillar in BudgetPillar.standardPillars where normalizedShares[pillar] == nil {
      normalizedShares[pillar] = pillar.defaultTargetShare
    }
    _shares = State(
      initialValue: Dictionary(uniqueKeysWithValues: normalizedShares.map { key, value in
        (key, max(value, 0) * 100)
      })
    )
  }

  private var orderedPillars: [BudgetPillar] {
    BudgetPillar.sortedForDisplay(shares.keys)
  }

  private var totalSharePercent: Int {
    Int(shares.values.reduce(0, +).rounded())
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Target distribution") {
          Text(monthTitle)
            .foregroundStyle(.secondary)

          ForEach(orderedPillars, id: \.self) { pillar in
            TargetSlider(title: pillar.title, value: binding(for: pillar))

            if !pillar.isStandard {
              Button("Remove \(pillar.title)", role: .destructive) {
                shares.removeValue(forKey: pillar)
              }
            }
          }

          HStack {
            Text("Total")
            Spacer()
            Text("\(totalSharePercent)%")
              .foregroundStyle(totalSharePercent == 100 ? .secondary : AppTheme.Colors.warning)
          }

          if let validationMessage {
            Text(validationMessage)
              .font(.footnote)
              .foregroundStyle(AppTheme.Colors.warning)
          }
        }

        Section("Add custom pillar") {
          HStack {
            TextField("New pillar name", text: $newPillarName)
              .textInputAutocapitalization(.words)
              .disableAutocorrection(true)

            Button("Add") {
              addPillar()
            }
            .disabled(newPillarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Pillar Targets")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let normalized = Dictionary(uniqueKeysWithValues: shares.map { key, value in
              (key, max(value, 0) / 100)
            })
            onSave(normalized)
            successFeedbackTrigger += 1
            dismiss()
          }
          .disabled(totalSharePercent != 100 || shares.isEmpty)
        }
      }
    }
    .appSensoryFeedback(success: successFeedbackTrigger)
  }

  private func binding(for pillar: BudgetPillar) -> Binding<Double> {
    Binding(
      get: { shares[pillar] ?? 0 },
      set: { shares[pillar] = max($0, 0) }
    )
  }

  private func addPillar() {
    let rawName = newPillarName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let pillar = BudgetPillar(rawValue: rawName) else {
      validationMessage = "Enter a valid pillar name."
      return
    }
    guard shares[pillar] == nil else {
      validationMessage = "\(pillar.title) already exists."
      return
    }
    shares[pillar] = 0
    validationMessage = nil
    newPillarName = ""
  }
}

private struct TargetSlider: View {
  let title: String
  @Binding var value: Double

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(title)
        Spacer()
        Text("\(Int(value.rounded()))%")
          .foregroundStyle(.secondary)
      }

      Slider(value: $value, in: 0...100, step: 1)
    }
  }
}

private struct PlanItemEditorSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme

  @State private var title: String
  @State private var plannedAmount: PlanItemAmountInput
  @State private var pillar: BudgetPillar
  @State private var categoryId: String?
  @State private var splitMode: ExpenseSplitMode
  @State private var userSharePercent: Double
  @FocusState private var isAmountFocused: Bool
  @FocusState private var isTitleFocused: Bool
  @State private var validationMessage: String?
  @State private var successFeedbackTrigger = 0
  let availablePillars: [BudgetPillar]
  let availableCategories: [ExpenseCategoryResponse]
  let currencyCode: String?

  let itemID: UUID?
  let placeholderItemID: UUID?
  let onSave: (BudgetPlanItemDraft) -> Void

  private var filteredCategories: [ExpenseCategoryResponse] {
    availableCategories.filter { $0.pillar == nil || $0.pillar == pillar }
  }

  init(
    draft: BudgetPlanItemDraft,
    availablePillars: [BudgetPillar],
    availableCategories: [ExpenseCategoryResponse] = [],
    currencyCode: String?,
    onSave: @escaping (BudgetPlanItemDraft) -> Void
  ) {
    _title = State(initialValue: draft.title)
    _plannedAmount = State(
      initialValue: draft.itemID == nil
        ? PlanItemAmountInput()
        : PlanItemAmountInput(stored: draft.plannedAmount)
    )
    _pillar = State(initialValue: draft.pillar)
    _categoryId = State(initialValue: draft.categoryId)
    _splitMode = State(initialValue: draft.splitMode)
    _userSharePercent = State(initialValue: draft.userSharePercent)
    self.itemID = draft.itemID
    self.placeholderItemID = draft.placeholderItemID
    self.currencyCode = currencyCode
    self.availablePillars = availablePillars.isEmpty
      ? BudgetPillar.standardPillars
      : BudgetPillar.sortedForDisplay(availablePillars)
    self.availableCategories = availableCategories
    self.onSave = onSave
  }

  var body: some View {
    VStack(spacing: 0) {
      FormSheetHeader(
        title: itemID == nil ? "Add Planned Item" : "Edit Planned Item",
        onDismiss: { dismiss() }
      )

      ScrollView {
        VStack(spacing: 16) {
          FormCard(title: "Details") {
            FormTextField(
              icon: "text.cursor",
              iconColor: AppTheme.Colors.tint(for: colorScheme),
              placeholder: "Name",
              text: $title,
              autocapitalization: .words
            )
            .accessibilityIdentifier("expenses.planItemTitleField")
            .focused($isTitleFocused)

            FormDivider()

            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 12) {
                Image(systemName: "banknote")
                  .accessibilityHidden(true)
                  .font(.subheadline.weight(.medium))
                  .foregroundStyle(AppTheme.Colors.secondaryTint(for: colorScheme))
                  .frame(width: 24, alignment: .center)

                HStack(spacing: 4) {
                  if let symbol = MoneyFormatter.symbol(for: currencyCode) {
                    Text(symbol)
                      .typography(.label)
                      .foregroundStyle(.secondary)
                  }

                  TextField("Planned amount", text: $plannedAmount.text)
                    .typography(.label)
                    .keyboardType(.decimalPad)
                    .focused($isAmountFocused)
                    .onChange(of: plannedAmount.text) { _, newValue in
                      plannedAmount.text = MoneyInputParser.filtered(newValue)
                    }
                }
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 13)
              .overlay(
                RoundedRectangle(cornerRadius: 8)
                  .stroke(
                    validationMessage == nil ? Color.clear : AppTheme.Colors.danger,
                    lineWidth: validationMessage == nil ? 0 : 1.5
                  )
              )

              if let validationMessage {
                HStack(spacing: 6) {
                  Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                  Text(validationMessage)
                    .typography(.small)
                }
                .foregroundStyle(AppTheme.Colors.danger)
              }
            }
          }

          FormCard(title: "Category") {
            PillarPicker(
              label: "Pillar",
              icon: "square.stack.3d.up",
              iconColor: .orange,
              selectedPillar: $pillar
            )
          }

          FormCard(title: "Split") {
            SplitModeIndicator(
              splitMode: $splitMode,
              userSharePercent: $userSharePercent
            )
          }

          Spacer(minLength: 80)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
      }
      .scrollDismissesKeyboard(.interactively)

      FormActionBar(
        primaryLabel: "Save",
        isDisabled: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        accessibilityIdentifier: "expenses.planItemSaveButton"
      ) {
        guard let amount = plannedAmount.amount() else {
          validationMessage = PlanItemAmountInput.problem
          return
        }
        validationMessage = nil
        onSave(
          BudgetPlanItemDraft(
            itemID: itemID,
            placeholderItemID: placeholderItemID,
            title: title,
            plannedAmount: amount,
            pillar: pillar,
            categoryId: categoryId,
            splitMode: splitMode,
            userSharePercent: splitMode == .personal ? 100 : userSharePercent
          )
        )
        successFeedbackTrigger += 1
        dismiss()
      }
    }
    .background(AppTheme.Colors.pageBackground(for: colorScheme).ignoresSafeArea())
    .presentationDragIndicator(.visible)
    .appSensoryFeedback(success: successFeedbackTrigger)
    .onChange(of: pillar) { _, _ in categoryId = nil }
  }
}

/// How Record Spend was opened. The camera and the form are one sheet.
private enum RecordSpendEntry: Identifiable {
  case form, scan

  var id: Self { self }
}

struct RecordSpendSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme

  let monthTitle: String
  let editingActivity: BudgetActivity?
  let initialPillar: BudgetPillar
  let availablePillars: [BudgetPillar]
  /// The plan of the month that the expense's date is in.
  let planItems: (Date) -> [BudgetPlanItem]
  let availableCategories: [ExpenseCategoryResponse]
  let onSave: @MainActor (BudgetActivityDraft) async -> Bool

  @State private var fields: ExpenseFormFields
  @State private var planLink: PlanLinkChoice
  @State private var splitMode: ExpenseSplitMode = .personal
  @State private var userSharePercent: Double = 100
  @State private var isScanning: Bool
  /// Cancelling the scanner closes the sheet when the form was never shown.
  @State private var hasShownForm: Bool
  @State private var isSaving = false
  @State private var saveErrorMessage: String?
  @State private var successFeedbackTrigger = 0

  private var filteredCategories: [ExpenseCategoryResponse] {
    availableCategories.filter { $0.pillar == nil || $0.pillar == fields.pillar }
  }

  init(
    monthTitle: String,
    selectedMonthStart: Date,
    editingActivity: BudgetActivity? = nil,
    initialPillar: BudgetPillar = .fundamentals,
    availablePillars: [BudgetPillar],
    planItems: @escaping (Date) -> [BudgetPlanItem],
    availableCategories: [ExpenseCategoryResponse] = [],
    budget: any ReceiptBudgetProviding,
    prefillDraft: BudgetActivityDraft? = nil,
    /// Household default share for a new shared expense; 100 when none is set.
    defaultSharePercent: Double = 100,
    startsScanning: Bool = false,
    onSave: @escaping @MainActor (BudgetActivityDraft) async -> Bool
  ) {
    self.monthTitle = monthTitle
    self.editingActivity = editingActivity
    self.initialPillar = initialPillar
    let prefill = prefillDraft
    let pillar = editingActivity?.pillar ?? prefill?.pillar ?? initialPillar
    let date = editingActivity?.occurredOn ?? prefill?.occurredOn ?? Self.defaultDate(for: selectedMonthStart)
    // With the expense's own, which can be a pillar of another month's budget.
    self.availablePillars = BudgetPillar.sortedForDisplay(
      (availablePillars.isEmpty ? BudgetPillar.standardPillars : availablePillars) + [pillar]
    )
    self.planItems = planItems
    self.availableCategories = availableCategories
    self.onSave = onSave
    _fields = State(initialValue: ExpenseFormFields(
      title: editingActivity?.title ?? prefill?.title ?? "",
      amountText: Self.amountText(for: editingActivity?.amount ?? prefill?.amount),
      occurredOn: date,
      notes: Self.initialNotes(editing: editingActivity, prefill: prefill),
      pillar: pillar,
      categoryId: Self.initialCategoryID(editing: editingActivity, prefill: prefill),
      budget: budget
    ))
    _planLink = State(initialValue: PlanLinkChoice(itemID: editingActivity?.linkedPlanItemID, date: date, pillar: pillar))
    _isScanning = State(initialValue: startsScanning)
    _hasShownForm = State(initialValue: !startsScanning)
    _splitMode = State(initialValue: editingActivity?.splitMode ?? prefill?.splitMode ?? .personal)
    _userSharePercent = State(initialValue: editingActivity?.userSharePercent ?? prefill?.userSharePercent ?? defaultSharePercent)
  }

  var body: some View {
    Group {
      if isScanning {
        ReceiptScannerView(onScan: fill, onCancel: cancelScan, onEnterManually: showForm)
      } else {
        form
      }
    }
    .presentationDragIndicator(.visible)
    // Starts again after the form and the scanner have changed places.
    .task(id: fields.budgetCheckID) { await fields.checkBudget() }
  }

  private var form: some View {
    VStack(spacing: 0) {
      FormSheetHeader(
        title: editingActivity == nil ? String(localized: "Record Spend") : String(localized: "Edit Spend"),
        subtitle: monthTitle,
        onDismiss: { dismiss() }
      )

      ScrollView {
        VStack(spacing: 16) {
          // Month tag
          HStack {
            FormInfoTag(text: monthTitle, icon: "calendar")
            Spacer()
          }

          // An expense that is edited keeps the receipt it was saved with.
          if editingActivity == nil {
            FormCard {
              Button { isScanning = true } label: {
                Label("Scan receipt", systemImage: "doc.text.viewfinder")
                  .typography(.label)
                  .padding(.vertical, 8)
                  .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                  .padding(.horizontal, 16)
                  .contentShape(.rect)
              }
              .buttonStyle(.plain)
              .foregroundStyle(AppTheme.Colors.tint)
              .disabled(isSaving)
              .accessibilityIdentifier("expenses.scanReceipt")
            }
          }

          FormCard(title: String(localized: "Spend")) {
            FormTextField(
              icon: "text.cursor",
              iconColor: AppTheme.Colors.tint(for: colorScheme),
              placeholder: String(localized: "Title"),
              text: $fields.title,
              autocapitalization: .words,
              disableAutocorrection: true
            )
            .accessibilityIdentifier("expenses.expenseTitleField")

            FormDivider()

            HStack(spacing: 12) {
              Image(systemName: "banknote")
                .accessibilityHidden(true)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.Colors.secondaryTint)
                .formIconFrame()

              HStack(spacing: 4) {
                if let symbol = MoneyFormatter.symbol(for: fields.amountCurrency) {
                  Text(symbol)
                    .typography(.label)
                    .foregroundStyle(.secondary)
                }

                TextField("Amount", text: $fields.amountText)
                  .typography(.label)
                  .keyboardType(.decimalPad)
                  .disabled(fields.isAmountLocked)
                  .accessibilityIdentifier("expenses.expenseAmountField")
                  .onChange(of: fields.amountText) { _, newValue in
                    fields.amountText = MoneyInputParser.filtered(newValue)
                  }
              }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if ExpenseCurrencyRow.isNeeded(for: fields) {
              ExpenseCurrencyRow(fields: fields)
                .padding(.horizontal, 16)
                .padding(.bottom, 13)
            }

            FormDivider()

            FormRow(icon: "calendar", iconColor: .orange, label: String(localized: "Date")) {
              DatePicker("", selection: $fields.occurredOn, displayedComponents: .date)
                .labelsHidden()
            }
          }

          FormCard(title: String(localized: "Category")) {
            PillarPicker(
              label: String(localized: "Pillar"),
              icon: "square.stack.3d.up",
              iconColor: .purple,
              pillars: availablePillars,
              selectedPillar: $fields.pillar
            )

            if let basis = fields.suggestionBasis {
              FormRowNote { SuggestedPillarCaption(basis: basis) }
            }

            if !filteredCategories.isEmpty {
              FormDivider()
              FormRow(icon: "tag", iconColor: .teal, label: String(localized: "Category")) {
                Picker("Category", selection: $fields.categoryId) {
                  Text("None").tag(String?.none)
                  ForEach(filteredCategories) { cat in
                    Text(cat.name).tag(Optional(cat.id))
                  }
                }
                .labelsHidden()
                .accessibilityIdentifier("expenses.expenseCategoryPicker")
              }
            }

            FormDivider()

            FormRow(icon: "link", iconColor: AppTheme.Colors.tint(for: colorScheme), label: String(localized: "Link to plan")) {
              Picker("Link", selection: Binding(
                get: { linkedPlanItemID },
                set: { planLink = PlanLinkChoice(itemID: $0, date: fields.occurredOn, pillar: fields.pillar) }
              )) {
                Text("None").tag(UUID?.none)
                ForEach(filteredItems) { item in
                  Text(item.title).tag(Optional(item.id))
                }
              }
              .labelsHidden()
            }
          }

          FormCard(title: String(localized: "Split")) {
            SplitModeIndicator(
              splitMode: $splitMode,
              userSharePercent: $userSharePercent
            )
          }

          FormCard(title: String(localized: "Notes")) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Image(systemName: "note.text")
                .accessibilityHidden(true)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .formIconFrame()

              TextField("Optional notes", text: $fields.notes, axis: .vertical)
                .lineLimit(2...5)
                .typography(.label)
                .accessibilityIdentifier("expenses.expenseNotesField")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
          }

          Spacer(minLength: 80)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
      }
      .scrollDismissesKeyboard(.interactively)

      // Outside the scroll view, so it shows wherever the form is scrolled to.
      if let saveErrorMessage {
        FormErrorBanner(message: saveErrorMessage)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 20)
          .padding(.bottom, 8)
      }

      FormActionBar(
        primaryLabel: editingActivity == nil ? String(localized: "Save") : String(localized: "Save changes"),
        isLoading: isSaving,
        isDisabled: fields.savedAmount == nil || (isTitleBlank && linkedPlanItemID == nil),
        accessibilityIdentifier: "expenses.expenseSaveButton"
      ) {
        guard !isSaving, let saved = fields.savedAmount else { return }

        let resolvedTitle = isTitleBlank
          ? filteredItems.first(where: { $0.id == linkedPlanItemID })?.title ?? ""
          : fields.title
        let draft = BudgetActivityDraft(
          title: resolvedTitle,
          amount: saved.amount,
          pillar: fields.pillar,
          occurredOn: fields.occurredOn,
          linkedPlanItemID: linkedPlanItemID,
          categoryId: fields.categoryId,
          splitMode: splitMode,
          userSharePercent: splitMode == .personal ? 100 : userSharePercent,
          foreignAmount: saved.foreignAmount,
          foreignCurrency: saved.foreignCurrency,
          exchangeRate: saved.exchangeRate,
          notes: Self.draftNotes(fields.notes, isEditing: editingActivity != nil),
          receiptMetadata: fields.receiptMetadata
        )

        Task { @MainActor in
          saveErrorMessage = nil
          isSaving = true
          let didSave = await onSave(draft)
          isSaving = false
          if didSave {
            successFeedbackTrigger += 1
            dismiss()
          } else {
            saveErrorMessage = String(localized: "Could not save expense. Please try again.")
          }
        }
      }
    }
    .background(AppTheme.Colors.pageBackground.ignoresSafeArea())
    .appSensoryFeedback(success: successFeedbackTrigger)
    .onChange(of: planLink.itemID) { _, newValue in
      guard let newValue, let item = planItems(fields.occurredOn).first(where: { $0.id == newValue }) else { return }
      fields.keepPillar()
      splitMode = item.splitMode
      userSharePercent = item.userSharePercent
    }
  }

  private var isTitleBlank: Bool {
    fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func showForm() {
    isScanning = false
    hasShownForm = true
  }

  private func cancelScan() {
    if hasShownForm { showForm() } else { dismiss() }
  }

  private func fill(from scan: ReceiptScan) {
    showForm()
    saveErrorMessage = nil
    Task { await fields.fill(from: scan, pillars: availablePillars, categories: availableCategories) }
  }

  static func initialCategoryID(editing activity: BudgetActivity?, prefill: BudgetActivityDraft?) -> String? {
    activity.map(\.categoryId) ?? prefill?.categoryId
  }

  static func initialNotes(editing activity: BudgetActivity?, prefill: BudgetActivityDraft?) -> String {
    (activity.map(\.notes) ?? prefill?.notes) ?? ""
  }

  /// An edit always sends the field, even empty: `keepingHiddenFields(of:)`
  /// reads nil as "keep the old note", so a cleared one would come back.
  static func draftNotes(_ text: String, isEditing: Bool) -> String? {
    let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return isEditing || !isBlank ? text : nil
  }

  /// The link that is shown and saved.
  private var linkedPlanItemID: UUID? {
    planLink.itemID(on: fields.occurredOn, pillar: fields.pillar, items: planItems(fields.occurredOn))
  }

  private var filteredItems: [BudgetPlanItem] {
    planItems(fields.occurredOn).filter { $0.pillar == fields.pillar }
  }

  static func amountText(for amount: Double?, locale: Locale = .current) -> String {
    amount.map { MoneyInputParser.text(for: $0, locale: locale) } ?? ""
  }

  private static func defaultDate(for monthStart: Date) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone.current
    let today = Date()
    let day = calendar.component(.day, from: today)
    let monthRange = calendar.range(of: .day, in: .month, for: monthStart)
    let maxDay = monthRange?.count ?? 28
    let clampedDay = min(day, maxDay)
    let comps = calendar.dateComponents([.year, .month], from: monthStart)
    return calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: clampedDay)) ?? monthStart
  }
}

private struct HouseholdPartnerEditorSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  /// Whether a household default is set at all. Nil and 0 mean different things
  /// server-side — "no default" versus "the partner pays everything" — so the
  /// toggle carries that distinction rather than overloading the slider.
  @State private var hasDefaultShare: Bool
  @State private var defaultShare: Double

  let onSave: (String?, Double?) -> Void

  init(currentName: String, currentDefaultShare: Double?, onSave: @escaping (String?, Double?) -> Void) {
    _name = State(initialValue: currentName)
    _hasDefaultShare = State(initialValue: currentDefaultShare != nil)
    _defaultShare = State(initialValue: currentDefaultShare ?? 50)
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Partner") {
          TextField("Name", text: $name)
        }

        Section {
          Toggle("Set a default split", isOn: $hasDefaultShare.animation())
          if hasDefaultShare {
            TargetSlider(title: "Your share", value: $defaultShare)
            HStack {
              Text("You pay \(Int(defaultShare.rounded()))%")
              Spacer()
              Text("\(name.isEmpty ? "Partner" : name) pays \(100 - Int(defaultShare.rounded()))%")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        } header: {
          Text("Default split")
        } footer: {
          Text("New shared items start at this split. Existing items are not changed.")
        }
      }
      .navigationTitle("Household Partner")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            onSave(
              trimmed.isEmpty ? nil : trimmed,
              hasDefaultShare ? defaultShare.rounded() : nil
            )
            dismiss()
          }
        }
      }
    }
  }
}

// MARK: - Month Picker Header

private struct MonthPickerHeader: View {
  @Binding var selectedMonth: Date
  let availableMonths: [Date]
  @Environment(\.colorScheme) private var colorScheme

  var currentIndex: Int {
    availableMonths.firstIndex(where: {
      Calendar.current.isDate($0, inSameDayAs: selectedMonth)
    }) ?? 0
  }

  var monthDisplayText: String {
    selectedMonth.formatted(.dateTime.month(.wide).year())
  }

  var monthCountText: String {
    let total = availableMonths.count
    return "Month \(currentIndex + 1) of \(total)"
  }

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 12) {
        Button(action: selectPreviousMonth) {
          Image(systemName: "chevron.left")
            .typography(.small, weight: .semibold)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .foregroundStyle(AppTheme.Colors.tint)
        }
        .disabled(currentIndex == 0)
        .accessibilityLabel("Previous month")

        VStack(spacing: 4) {
          Text(monthDisplayText)
            .font(.headline.weight(.semibold))
          Text(monthCountText)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)

        Button(action: selectNextMonth) {
          Image(systemName: "chevron.right")
            .typography(.small, weight: .semibold)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .foregroundStyle(AppTheme.Colors.tint)
        }
        .disabled(currentIndex >= availableMonths.count - 1)
        .accessibilityLabel("Next month")
      }

      Divider()
        .opacity(0.3)
    }
    .padding(.vertical, 8)
    .padding(.horizontal, 8)
    .background(AppTheme.Colors.tertiaryFill)
    .clipShape(.rect(cornerRadius: 12))
  }

  private func selectPreviousMonth() {
    guard currentIndex > 0 else { return }
    selectedMonth = availableMonths[currentIndex - 1]
  }

  private func selectNextMonth() {
    guard currentIndex < availableMonths.count - 1 else { return }
    selectedMonth = availableMonths[currentIndex + 1]
  }
}
