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
            VStack(spacing: 28) {
              VStack(alignment: .leading, spacing: 12) {
                VigilPageHeader(watch: .spending, title: "Budget")
                BudgetMonthSwitcher(
                  selectedMonth: selectedMonthBinding,
                  earlierMonth: viewModel.earlierMonth,
                  laterMonth: viewModel.laterMonth
                )
                // The arrow's tap area is wider than the arrow, which lines up with the text.
                .padding(.leading, -14)
                BudgetHero(
                  standing: viewModel.selectedMonthStanding,
                  pace: BudgetPace(monthStart: viewModel.selectedMonthStart, today: .now),
                  monthName: viewModel.selectedMonthStart.formatted(.dateTime.month(.wide)),
                  partnerPart: viewModel.selectedMonthPartnerPart,
                  partnerName: viewModel.partnerDisplayName == "Partner"
                    ? String(localized: "Your partner") : viewModel.partnerDisplayName,
                  currencyCode: viewModel.budgetCurrencyCode,
                  onSetBudget: presentSalaryEditor
                )
              }
              .padding(.horizontal, 16)
              .padding(.top, 4)

              BudgetSpendingSection(viewModel: viewModel)
                .padding(.horizontal, 16)

              planSection
                .padding(.horizontal, 16)

              FinancingCommitmentsSection { isShowingFinancingPlanner = true }
                .padding(.horizontal, 16)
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
      // The card shows the currency it was loaded with.
      .task(id: viewModel.selectedMonthSnapshot.map { [$0.id.uuidString, $0.currencyCode ?? ""] }) {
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
  // The icons have no font: the bar cuts off those that grow with the text size.
  @ViewBuilder
  private var toolbarActions: some View {
    Button(action: presentRecordSpend) {
      Image(systemName: "plus.circle")
    }
    .buttonStyle(.borderedProminent)
    .tint(AppTheme.Colors.tint(for: colorScheme))
    .accessibilityLabel("Record spend")
    .accessibilityIdentifier("expenses.recordSpendButton")

    Menu {
      // No Pro check: a receipt's QR code is read for free.
      Button("Scan receipt", systemImage: "doc.text.viewfinder", action: presentReceiptScan)
        .accessibilityIdentifier("expenses.scanReceiptButton")
      Button("Scan several receipts", systemImage: "doc.on.doc") { ifPro { isReceiptBatchPresented = true } }
      Button("Plan a purchase", systemImage: "calendar.badge.plus") { isShowingFinancingPlanner = true }
        .accessibilityIdentifier("expenses.planFinancing")
      Button("Recurring", systemImage: "arrow.clockwise", action: presentRecurringManager)
      Divider()
      Button("Plan next month", systemImage: "calendar", action: viewModel.createNextMonthPlan)
      Button("Adjust monthly budget", systemImage: "banknote", action: presentSalaryEditor)
      Button("Adjust pillar targets", systemImage: "slider.horizontal.3", action: presentTargetEditor)
      Button("Add pillar", systemImage: "square.stack.3d.up", action: presentTargetEditor)
      Divider()
      Button("Household partner", systemImage: "person.2") { ifPro(presentPartnerEditor) }
      Button("Alert settings", systemImage: "bell.badge") { isAlertPolicyPresented = true }
      Button("Import spreadsheet", systemImage: "tablecells") { ifPro { isSpreadsheetImportPresented = true } }
      Divider()
      Button("Delete this month plan", systemImage: "trash", role: .destructive, action: viewModel.deleteCurrentSnapshot)
    } label: {
      Image(systemName: "ellipsis.circle")
        .accessibilityLabel("More actions")
    }
    .accessibilityLabel("Expense actions")
    .accessibilityIdentifier("expenses.moreMenu")
  }

  private var planSection: some View {
    let items = (viewModel.selectedMonthSnapshot?.items ?? []).sorted(by: planItemSortOrder)
    return BudgetPlanSection(
      items: items,
      rows: BudgetPlanRow.rows(
        items: items, activities: viewModel.selectedMonthActivities, names: SpendingCategoryNames(viewModel.categories)),
      currencyCode: viewModel.budgetCurrencyCode,
      planMonths: driftViewModel.discipline.flatMap(BudgetPlanSection.planMonthsText),
      canReallocate: !driftViewModel.eligibleCategories.isEmpty,
      recurringTemplates: viewModel.recurringTemplates,
      onAdd: { presentNewPlanItemDraft(pillar: .fundamentals) },
      onEdit: presentExistingPlanItemDraft,
      onDelete: { itemToDelete = $0 },
      onReallocate: { ifPro { isReallocationPresented = true } },
      onLogRecurring: { recurringTemplateToLog = $0 },
      onManageRecurring: presentRecurringManager
    )
  }

  private func ifPro(_ action: () -> Void) {
    if billingManager.isPro { action() } else { isPaywallPresented = true }
  }

  private func presentRecurringManager() {
    ifPro { isRecurringManagerPresented = true }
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
    NetSalaryEditorSheet(month: viewModel.selectedMonthStart, store: viewModel)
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
    } onDelete: { itemID in
      destructiveFeedbackTrigger += 1
      viewModel.removePlanItem(itemID)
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

private struct PillarTargetsEditorSheet: View {
  @Environment(\.dismiss) private var dismiss

  let monthTitle: String
  let onSave: ([BudgetPillar: Double]) async throws -> Void

  @State private var shares: [BudgetPillar: Double]
  @State private var isSaving = false
  /// Why the last save did nothing. Gone with the next change.
  @State private var problem: MonthlyBudgetEditor.Problem?
  @State private var newPillarName: String = ""
  @State private var validationMessage: String?
  @State private var successFeedbackTrigger = 0

  init(
    monthTitle: String,
    currentShares: [BudgetPillar: Double],
    onSave: @escaping ([BudgetPillar: Double]) async throws -> Void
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
      .disabled(isSaving)
      .listStyle(.insetGrouped)
      .safeAreaInset(edge: .bottom) {
        if let problem { BudgetProblemBanner(problem: problem) }
      }
      .navigationTitle("Pillar Targets")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
            .disabled(isSaving)
        }

        ToolbarItem(placement: .confirmationAction) {
          Button { Task { await save() } } label: {
            HStack(spacing: 6) {
              Text("Save")
              if isSaving { ProgressView() }
            }
          }
          .disabled(totalSharePercent != 100 || shares.isEmpty || isSaving)
        }
      }
    }
    .interactiveDismissDisabled(isSaving)
    .onChange(of: shares) { problem = nil }
    .appSensoryFeedback(success: successFeedbackTrigger)
  }

  private func save() async {
    guard !isSaving else { return }
    isSaving = true
    defer { isSaving = false }
    problem = nil
    do {
      try await onSave(shares.mapValues { max($0, 0) / 100 })
      successFeedbackTrigger += 1
      dismiss()
    } catch {
      problem = MonthlyBudgetEditor.Problem(error)
    }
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
  /// Called after the person has confirmed.
  let onDelete: (UUID) -> Void
  @State private var isConfirmingDelete = false

  private var filteredCategories: [ExpenseCategoryResponse] {
    availableCategories.filter { $0.pillar == nil || $0.pillar == pillar }
  }

  init(
    draft: BudgetPlanItemDraft,
    availablePillars: [BudgetPillar],
    availableCategories: [ExpenseCategoryResponse] = [],
    currencyCode: String?,
    onSave: @escaping (BudgetPlanItemDraft) -> Void,
    onDelete: @escaping (UUID) -> Void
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
    self.onDelete = onDelete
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
                    .accessibilityIdentifier("expenses.planItemAmountField")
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

          if let itemID { deleteButton(itemID) }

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

  private func deleteButton(_ itemID: UUID) -> some View {
    Button(role: .destructive) { isConfirmingDelete = true } label: {
      Text("Delete planned item")
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.danger)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("expenses.planItemDeleteButton")
    // On the button, because iOS 26 shows the dialog as a bubble pointing at its view.
    .confirmationDialog("Delete planned item?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
      Button("Delete", role: .destructive) {
        onDelete(itemID)
        dismiss()
      }
    }
  }
}

/// How Record Spend was opened. The camera and the form are one sheet.
enum RecordSpendEntry: Identifiable {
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
  @State private var page: SpendSheetPage
  @State private var isSaving = false
  @FocusState private var isAmountFocused: Bool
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
    _page = State(initialValue: SpendSheetPage(startsScanning: startsScanning))
    _splitMode = State(initialValue: editingActivity?.splitMode ?? prefill?.splitMode ?? .personal)
    _userSharePercent = State(initialValue: editingActivity?.userSharePercent ?? prefill?.userSharePercent ?? defaultSharePercent)
  }

  var body: some View {
    Group {
      if page.isScanning {
        ReceiptScannerView(onScan: fill, onCancel: cancelScan, onEnterManually: { page.showForm() })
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

          FormCard(title: String(localized: "Spend")) {
            amountField

            if ExpenseCurrencyRow.isNeeded(for: fields) {
              ExpenseCurrencyRow(fields: fields)
                .padding(.horizontal, 16)
                .padding(.bottom, 13)
            }

            FormDivider()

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

            FormRow(icon: "calendar", iconColor: .orange, label: String(localized: "Date")) {
              DatePicker("", selection: $fields.occurredOn, displayedComponents: .date)
                .labelsHidden()
            }
          }

          // An expense that is edited keeps the receipt it was saved with.
          if editingActivity == nil {
            FormCard {
              Button { page.showScanner() } label: {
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
        isDisabled: !fields.canSaveAmount || (isTitleBlank && linkedPlanItemID == nil),
        accessibilityIdentifier: "expenses.expenseSaveButton"
      ) {
        guard !isSaving, fields.canSaveAmount, let saved = fields.savedAmount else { return }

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

  /// First and largest, with the keyboard up: most expenses are an amount and
  /// a word.
  private var amountField: some View {
    VStack(spacing: 2) {
      Text("Amount")
        .typography(.nano)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .accessibilityHidden(true)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        if let symbol = MoneyFormatter.symbol(for: fields.amountCurrency) {
          Text(symbol)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        TextField("Amount", text: $fields.amountText, prompt: Text(verbatim: "0"))
          .keyboardType(.decimalPad)
          .focused($isAmountFocused)
          .disabled(fields.isAmountLocked)
          .fixedSize()
          .accessibilityLabel("Amount")
          .accessibilityIdentifier("expenses.expenseAmountField")
          .onChange(of: fields.amountText) { _, newValue in
            fields.amountText = MoneyInputParser.filtered(newValue)
          }
      }
      .typography(.displayNumber)
      .monospacedDigit()
      .foregroundStyle(AppTheme.Colors.foreground)
      // Larger, a long amount would leave the card.
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    .frame(maxWidth: .infinity, minHeight: 88)
    // The field itself is only as wide as its text.
    .contentShape(.rect)
    .onTapGesture { isAmountFocused = true }
    .onAppear {
      // Not over an amount that is there already, from a receipt or an edit.
      if fields.amountText.isEmpty { isAmountFocused = true }
    }
  }

  private var isTitleBlank: Bool {
    fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func cancelScan() {
    if !page.cancelScan() { dismiss() }
  }

  private func fill(from scan: ReceiptScan) {
    page.showForm()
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
