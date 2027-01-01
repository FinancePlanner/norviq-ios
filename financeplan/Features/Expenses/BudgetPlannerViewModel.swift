import Foundation
import OSLog
import Factory
import Observation
import StockPlanShared

@Observable @MainActor
final class BudgetPlannerViewModel: BudgetPlannerStoreProtocol, ActivityTimelineStoreProtocol {
  private(set) var monthlySnapshots: [MonthlyBudgetSnapshot] = []
  /// Budgets whose change of currency failed, and may have been saved even so.
  /// The last known one is still shown, but a scan asks the server.
  private var uncertainCurrencies: Set<UUID> = []
  private(set) var activities: [BudgetActivity] = []
  private(set) var monthlySummaries: [BudgetMonthSummary] = []
  private(set) var yearlySummaries: [BudgetYearSummary] = []
  private(set) var reportSuggestions: [ReportSuggestionResponse] = []
  private(set) var categories: [ExpenseCategoryResponse] = []
  private(set) var recurringTemplates: [RecurringTemplateResponse] = []
  private(set) var isSuggestionsLoading = false
  private(set) var suggestionsUnavailable = false
  private(set) var partnerDisplayName: String = "Partner"
  /// Household default: the percentage of a shared item the user keeps, so 40
  /// means the partner covers 60%. Nil means no default has been set, which is
  /// distinct from 100 — see `seededUserSharePercent`.
  private(set) var householdDefaultSharePercent: Double?

  /// The share a newly created shared item starts at. Falls back to 100 when no
  /// household default exists, which is the behaviour that predates the setting.
  var seededUserSharePercent: Double {
    householdDefaultSharePercent ?? 100
  }
  var selectedMonthStart: Date = .now
  var isLoading = false
  var errorMessage: String?

  private let calendar: Calendar
  private let expensesService: any ExpensesServicing
  private let now: () -> Date
  /// Empty when nobody is signed in.
  private let signedInUserID: @MainActor () async -> String
  /// Month the planner last saw the clock in. When the calendar turns while the
  /// app is alive, the next load moves the selection onto the new month.
  private var lastObservedMonthStart: Date?
  private var hasLoadedOnce = false
  private var pendingForceReload = false
  /// Adjust monthly budget and Adjust pillar targets save one at a time: each
  /// also sends what it leaves unchanged. A "Yes" to the scan's question about
  /// the currency does not wait for them.
  private var isSavingBudget = false
  /// Goes up when a write of a budget starts and when it ends, so what was read
  /// before can be told from what the server has now.
  private var budgetWrites = 0
  /// Never log what the user typed or scanned. A server error can repeat it.
  private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
    category: "BudgetPlannerViewModel"
  )

  private let dateFormatter: DateFormatter = {
      let formatter = DateFormatter()
      formatter.dateFormat = "yyyy-MM-dd"
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone.current
      return formatter
  }()

  init(now: @escaping () -> Date = Date.init) {
    self.calendar = Calendar(identifier: .gregorian)
    self.expensesService = Container.shared.expensesService()
    self.now = now
    self.signedInUserID = { await Container.shared.authSessionStore().currentUserID }
    self.selectedMonthStart = self.calendar.startOfMonth(for: now())
  }

  // Without this, releasing a MainActor class hops to the main executor through the
  // iOS 18.0 back-deployed isolated-deinit path, which aborts (malloc: pointer being
  // freed was not allocated) on the iOS 26 simulator.
  nonisolated deinit {}

  init(
    monthlySnapshots: [MonthlyBudgetSnapshot],
    activities: [BudgetActivity],
    expensesService: any ExpensesServicing = Container.shared.expensesService(),
    signedInUserID: @escaping @MainActor () async -> String,
    now: @escaping () -> Date = Date.init
  ) {
    let calendar = Calendar(identifier: .gregorian)
    self.calendar = calendar
    self.expensesService = expensesService
    self.now = now
    self.signedInUserID = signedInUserID
    self.monthlySnapshots = monthlySnapshots.sorted { $0.monthStart < $1.monthStart }
    self.activities = activities.sorted { $0.occurredOn > $1.occurredOn }
    let availableMonths = Self.makeAvailableMonths(
      snapshots: self.monthlySnapshots,
      activities: self.activities,
      calendar: calendar
    )
    self.selectedMonthStart = availableMonths.first ?? calendar.startOfMonth(for: now())
    self.monthlySummaries = []
    self.yearlySummaries = []
  }

  func load(force: Bool = false) async {
      if !force, hasLoadedOnce { return }
      if isLoading {
          if force {
              pendingForceReload = true
          }
          return
      }

      isLoading = true
      isSuggestionsLoading = true
      suggestionsUnavailable = false
      errorMessage = nil

      do {
          let partner = try? await expensesService.getHouseholdPartner()
          if let partner {
              self.partnerDisplayName = partner.displayName ?? "Partner"
              self.householdDefaultSharePercent = partner.defaultUserSharePercent
          }
          let writes = budgetWrites
          async let snapshotsTask = expensesService.getSnapshots(year: nil, month: nil)
          async let itemsTask = expensesService.getAllPlanItems()
          async let expensesResultTask = expensesService.getExpenses(from: nil, to: nil)
          async let categoriesTask = expensesService.getCategories()
          async let monthlyReportsTask = expensesService.getMonthlyExpenseReports(from: nil, to: nil)
          async let yearlyReportsTask = expensesService.getYearlyExpenseReports(from: nil, to: nil)

          let (
            fetchedSnapshots,
            fetchedItems,
            expensesResult,
            fetchedCategories,
            fetchedMonthlyReports,
            fetchedYearlyReports
          ) = try await (
            snapshotsTask,
            itemsTask,
            expensesResultTask,
            categoriesTask,
            monthlyReportsTask,
            yearlyReportsTask
          )

          let (fetchedExpenses, _) = expensesResult

          self.categories = fetchedCategories
          do {
            self.recurringTemplates = try await expensesService.getRecurringTemplates()
          } catch {
            logger.warning("Recurring templates failed: \(error.localizedDescription)")
            self.recurringTemplates = []
          }
          guard writes == budgetWrites else {
            // Read before a budget was saved.
            isLoading = false
            pendingForceReload = false
            return await load(force: true)
          }
          self.uncertainCurrencies = []
          self.monthlySnapshots = mapSnapshots(
            snapshots: fetchedSnapshots,
            items: fetchedItems,
            categories: fetchedCategories
          )
          self.activities = fetchedExpenses.compactMap(mapExpenseResponse).sorted { $0.occurredOn > $1.occurredOn }
          self.monthlySummaries = fetchedMonthlyReports.compactMap(mapMonthSummary)
          self.yearlySummaries = fetchedYearlyReports.map(mapYearSummary)

          let availableMonths = Self.makeAvailableMonths(
            snapshots: self.monthlySnapshots,
            activities: self.activities,
            calendar: self.calendar
          )
          if let latest = availableMonths.first,
             !availableMonths.contains(where: { self.calendar.isDate($0, equalTo: self.selectedMonthStart, toGranularity: .month) }) {
              self.selectedMonthStart = latest
          }

          // A new calendar month lands the planner on that month (the server
          // rolls the plan forward when snapshots are listed). Only on the
          // first load or an actual month change, so a month the user picked
          // by hand survives every other reload.
          let currentMonth = self.calendar.startOfMonth(for: self.now())
          let monthChanged = self.lastObservedMonthStart.map {
            !self.calendar.isDate($0, equalTo: currentMonth, toGranularity: .month)
          } ?? true
          if monthChanged,
             availableMonths.contains(where: { self.calendar.isDate($0, equalTo: currentMonth, toGranularity: .month) }) {
              self.selectedMonthStart = currentMonth
          }
          self.lastObservedMonthStart = currentMonth

          do {
              let suggestionsResponse = try await expensesService.getReportSuggestions(from: nil, to: nil)
              self.reportSuggestions = suggestionsResponse.suggestions
              self.suggestionsUnavailable = false
          } catch {
              self.reportSuggestions = []
              self.suggestionsUnavailable = true
          }

          hasLoadedOnce = true
      } catch {
          self.errorMessage = "Could not load planner data: \(error.localizedDescription)"
      }

      isLoading = false
      isSuggestionsLoading = false

      if pendingForceReload {
          pendingForceReload = false
          await load(force: true)
      }
  }

  var topReportSuggestion: ReportSuggestionResponse? {
    reportSuggestions.first
  }

  var recentExpenseActivities: [BudgetActivity] {
    activities
      .sorted { $0.occurredOn > $1.occurredOn }
      .prefix(10)
      .map { $0 }
  }

  func dismissSuggestion(_ suggestion: ReportSuggestionResponse) {
      let previous = reportSuggestions
      reportSuggestions.removeAll { $0.id == suggestion.id }
      Task {
          do {
              try await expensesService.dismissReportSuggestion(id: suggestion.id)
          } catch {
              self.reportSuggestions = previous
              self.suggestionsUnavailable = true
          }
      }
  }

  func beginPlannedItemDraft(pillar: BudgetPillar) async -> BudgetPlanItemDraft? {
      do {
          _ = try await ensureSnapshotExistsForSelectedMonth()
          guard let selectedMonthSnapshotIndex else {
            throw NSError(
              domain: "BudgetPlannerViewModel",
              code: 1002,
              userInfo: [NSLocalizedDescriptionKey: "Could not resolve selected month snapshot."]
            )
          }
          let placeholderItem = BudgetPlanItem(
            title: "New item",
            plannedAmount: 0,
            pillar: pillar,
            splitMode: .personal,
            userSharePercent: 100
          )
          monthlySnapshots[selectedMonthSnapshotIndex].items.append(placeholderItem)
          monthlySnapshots[selectedMonthSnapshotIndex].items.sort {
            if $0.pillar == $1.pillar {
              return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return $0.pillar.rawValue < $1.pillar.rawValue
          }

          logger.debug("Planned item draft started")
          return BudgetPlanItemDraft(
            itemID: nil,
            placeholderItemID: placeholderItem.id,
            title: "",
            plannedAmount: 0,
            pillar: pillar,
            splitMode: .personal,
            // The split MODE stays the user's choice; only the percentage is
            // pre-filled, so it applies once they switch to Shared.
            userSharePercent: seededUserSharePercent
          )
      } catch {
          self.errorMessage = "Could not start a new planned item: \(error.localizedDescription)"
          logger.error("Failed to start planned item draft: \(error.localizedDescription, privacy: .private)")
          return nil
      }
  }

  func cancelPlanItemDraft(_ draft: BudgetPlanItemDraft) {
      guard let placeholderItemID = draft.placeholderItemID else { return }
      for index in monthlySnapshots.indices {
          monthlySnapshots[index].items.removeAll { $0.id == placeholderItemID }
      }
  }

  var availableMonths: [Date] {
    Self.makeAvailableMonths(
      snapshots: monthlySnapshots,
      activities: activities,
      calendar: calendar
    )
  }

  /// The months either side of the selected one. `availableMonths` is newest
  /// first, so a step by index went the wrong way.
  var earlierMonth: Date? { availableMonths.filter { $0 < selectedMonthStart }.max() }
  var laterMonth: Date? { availableMonths.filter { $0 > selectedMonthStart }.min() }

  var availableYears: [Int] {
    Array(
      Set(
        availableMonths.map { monthStart in
          calendar.component(.year, from: monthStart)
        }
      )
    )
    .sorted(by: >)
  }

  var selectedYear: Int {
    calendar.component(.year, from: selectedMonthStart)
  }

  var selectedMonthSnapshot: MonthlyBudgetSnapshot? {
    guard let index = selectedMonthSnapshotIndex else { return nil }
    return monthlySnapshots[index]
  }

  var selectedYearSummaries: [BudgetMonthSummary] {
    summaries(forYear: selectedYear)
  }

  var selectedYearActualTotal: Double {
    selectedYearSummaries.reduce(0) { $0 + $1.actual }
  }

  var selectedYearAverageActual: Double {
    guard !selectedYearSummaries.isEmpty else { return 0 }
    return selectedYearActualTotal / Double(selectedYearSummaries.count)
  }

  var selectedYearLastMonthLabel: String {
    selectedYearSummaries.last?.monthStart.formatted(.dateTime.month(.abbreviated)) ?? "No data"
  }

  var selectedYearChartPoints: [BudgetMonthChartPoint] {
    let year = selectedYear
    let summariesByMonth = Dictionary(
      uniqueKeysWithValues: selectedYearSummaries.map {
        (calendar.component(.month, from: $0.monthStart), $0)
      }
    )

    return (1...12).compactMap { month in
      guard let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else {
        return nil
      }

      return BudgetMonthChartPoint(
        monthStart: monthStart,
        label: monthStart.formatted(.dateTime.month(.narrow)),
        actual: summariesByMonth[month]?.actual ?? 0
      )
    }
  }

  /// The budget's currency: the selected month's snapshot, else the latest
  /// snapshot that names one. Nil until a snapshot has loaded, which prints
  /// " —" rather than guessing a currency.
  var budgetCurrencyCode: String? {
    MoneyFormatter.resolvedCode(selectedMonthSnapshot?.currencyCode)
      ?? monthlySnapshots.reversed().lazy
        .compactMap { MoneyFormatter.resolvedCode($0.currencyCode) }
        .first
  }

  /// For Today, which is about this month whichever one the planner shows. A
  /// month without a budget counts as having the latest one's.
  var currentMonthCurrencyCode: String? {
    MoneyFormatter.resolvedCode((snapshot(for: now()) ?? monthlySnapshots.last)?.currencyCode)
  }

  /// An expense is in the currency of its own month's budget, whichever month
  /// is selected. The server makes a missing budget from the latest one, and
  /// until the planner has loaded it that one's currency counts.
  func currencyCode(for activity: BudgetActivity) -> String? {
    let budget = snapshot(for: activity.occurredOn) ?? monthlySnapshots.last
    return MoneyFormatter.resolvedCode(budget?.currencyCode) ?? budgetCurrencyCode
  }

  /// The command deck lists the month on screen, not every expense ever.
  var commandDeckActivities: [BudgetActivity] {
    selectedMonthActivities
  }

  var selectedMonthActivities: [BudgetActivity] {
    activitiesForMonth(selectedMonthStart)
      .sorted { $0.occurredOn > $1.occurredOn }
  }

  var selectedMonthPillars: [BudgetPillar] {
    guard let snapshot = snapshot(for: selectedMonthStart) else {
      return BudgetPillar.standardPillars
    }
    return Self.resolvedPillars(snapshot: snapshot, activities: activitiesForMonth(selectedMonthStart))
  }

  var preferredInitialPillar: BudgetPillar {
    selectedMonthPillars.first ?? .fundamentals
  }

  func categories(for pillar: BudgetPillar) -> [ExpenseCategoryResponse] {
    categories.filter { $0.pillar == nil || $0.pillar == pillar }
  }

  func saveRecurringTemplate(_ request: RecurringTemplateRequest, templateId: String? = nil) {
    Task {
      do {
        if let templateId {
          let updated = try await expensesService.updateRecurringTemplate(templateId: templateId, payload: request)
          if let idx = recurringTemplates.firstIndex(where: { $0.id == templateId }) {
            recurringTemplates[idx] = updated
          }
        } else {
          let created = try await expensesService.createRecurringTemplate(payload: request)
          recurringTemplates.append(created)
        }
      } catch {
        self.errorMessage = error.localizedDescription
      }
    }
  }

  func deleteRecurringTemplate(_ templateId: String) {
    recurringTemplates.removeAll { $0.id == templateId }
    Task {
      do {
        try await expensesService.deleteRecurringTemplate(templateId: templateId)
      } catch {
        self.errorMessage = error.localizedDescription
        await load(force: true)
      }
    }
  }

  func draftFromRecurringTemplate(_ template: RecurringTemplateResponse) -> BudgetActivityDraft {
    BudgetActivityDraft(
      title: template.title,
      amount: template.amount,
      pillar: template.pillar,
      occurredOn: Date(),
      categoryId: template.categoryId,
      splitMode: template.splitMode,
      userSharePercent: template.userSharePercent
    )
  }

  var selectedMonthSummaries: [PillarPlanningSummary] {
    selectedMonthPillars.map { pillar in
      PillarPlanningSummary(
        pillar: pillar,
        targetAmount: targetAmount(for: pillar, monthStart: selectedMonthStart),
        plannedAmount: plannedTotal(for: pillar, monthStart: selectedMonthStart),
        actualAmount: actualTotal(for: pillar, monthStart: selectedMonthStart),
        unplannedActualAmount: unplannedActual(for: pillar, monthStart: selectedMonthStart)
      )
    }
  }
  
  func previousMonthPillarActual(for pillar: BudgetPillar) -> Double? {
    guard let previousMonth = calendar.date(byAdding: .month, value: -1, to: selectedMonthStart) else {
      return nil
    }
    let previousMonthStart = calendar.startOfMonth(for: previousMonth)
    return actualTotal(for: pillar, monthStart: previousMonthStart)
  }

  var selectedMonthPlannedTotal: Double {
    selectedMonthSnapshot?.items.reduce(0) { $0 + $1.plannedAmount } ?? 0
  }

  var selectedMonthActualTotal: Double {
    actualTotal(for: selectedMonthStart)
  }

  var selectedMonthMyPlannedTotal: Double {
    selectedMonthSnapshot?.items.reduce(0) { $0 + myPortion(of: $1.plannedAmount, splitMode: $1.splitMode, userSharePercent: $1.userSharePercent) } ?? 0
  }

  var selectedMonthPartnerPlannedTotal: Double {
    selectedMonthSnapshot?.items.reduce(0) { $0 + partnerPortion(of: $1.plannedAmount, splitMode: $1.splitMode, userSharePercent: $1.userSharePercent) } ?? 0
  }

  var selectedMonthMyActualTotal: Double {
    selectedMonthActivities.reduce(0) { $0 + myPortion(of: $1.amount, splitMode: $1.splitMode, userSharePercent: $1.userSharePercent) }
  }

  var selectedMonthPartnerActualTotal: Double {
    selectedMonthActivities.reduce(0) { $0 + partnerPortion(of: $1.amount, splitMode: $1.splitMode, userSharePercent: $1.userSharePercent) }
  }

  var selectedMonthRemainingToAllocate: Double {
    (selectedMonthSnapshot?.netSalary ?? 0) - selectedMonthPlannedTotal
  }

  var selectedMonthAvailableAfterPillarPlan: Double {
    selectedMonthRemainingToAllocate
  }

  /// Counts the user's share of shared amounts, as Today and Reports do.
  var selectedMonthStanding: BudgetStanding {
    BudgetStanding(
      budget: selectedMonthSnapshot?.netSalary ?? 0,
      planned: selectedMonthMyPlannedTotal,
      spent: selectedMonthMyActualTotal
    )
  }

  /// The partner's part of the month's spending, nil when there is none.
  var selectedMonthPartnerPart: Double? {
    let part = selectedMonthPartnerActualTotal
    return part == 0 ? nil : part
  }

  var selectedMonthLeftAfterSpending: Double {
    selectedMonthStanding.left
  }

  var selectedMonthDisplayTitle: String {
    selectedMonthStart.formatted(.dateTime.month(.wide).year())
  }

  func selectMonth(_ monthStart: Date) {
    selectedMonthStart = calendar.startOfMonth(for: monthStart)
  }

  /// Foreground check: reload when the calendar month moved since the last load,
  /// or when the current month is still missing (the device can reach the 1st
  /// hours before the server's UTC month does, so keep asking until it exists).
  func refreshIfMonthChanged() async {
    guard hasLoadedOnce else { return }
    let currentMonth = calendar.startOfMonth(for: now())
    let monthChanged = lastObservedMonthStart.map {
      !calendar.isDate($0, equalTo: currentMonth, toGranularity: .month)
    } ?? true
    let currentMonthMissing = !availableMonths.contains {
      calendar.isDate($0, equalTo: currentMonth, toGranularity: .month)
    }
    guard monthChanged || currentMonthMissing else { return }
    await load(force: true)
  }

  func selectYear(_ year: Int) {
    guard let latestMonthInYear = availableMonths.first(where: {
      calendar.component(.year, from: $0) == year
    }) else { return }
    selectedMonthStart = latestMonthInYear
  }

  func createNextMonthPlan() {
    let nextMonth = calendar.date(byAdding: .month, value: 1, to: selectedMonthStart) ?? now()
    let nextMonthStart = calendar.startOfMonth(for: nextMonth)

    guard !monthlySnapshots.contains(where: { calendar.isDate($0.monthStart, equalTo: nextMonthStart, toGranularity: .month) }) else {
      selectedMonthStart = nextMonthStart
      return
    }

    let template = selectedMonthSnapshot ?? monthlySnapshots.last ?? MonthlyBudgetSnapshot(
      monthStart: calendar.startOfMonth(for: selectedMonthStart),
      netSalary: 0,
      targetShares: BudgetPillar.defaultShares,
      items: []
    )
    let newSnapshot = MonthlyBudgetSnapshot(
      id: UUID(),
      monthStart: nextMonthStart,
      netSalary: template.netSalary,
      targetShares: template.targetShares,
      items: template.items.map {
        BudgetPlanItem(
          id: UUID(),
          title: $0.title,
          plannedAmount: $0.plannedAmount,
          pillar: $0.pillar,
          categoryId: $0.categoryId,
          categoryName: $0.categoryName,
          splitMode: $0.splitMode,
          userSharePercent: $0.userSharePercent,
          targetType: $0.targetType,
          incomePercentage: $0.incomePercentage,
          thresholdOverride: $0.thresholdOverride,
          allocationKind: $0.allocationKind,
          reallocationEligible: $0.reallocationEligible,
          destinationFinancialGoalId: $0.destinationFinancialGoalId,
          destinationPortfolioListId: $0.destinationPortfolioListId
        )
      }
    )

    monthlySnapshots.append(newSnapshot)
    monthlySnapshots.sort { $0.monthStart < $1.monthStart }
    selectedMonthStart = nextMonthStart

    Task {
        do {
            var stringShares: [String: Double] = [:]
            for (k, v) in template.targetShares { stringShares[k.rawValue] = v }

            let req = BudgetSnapshotRequest(monthStart: self.dayString(from: nextMonthStart), netSalary: template.netSalary, targetShares: stringShares)
            let createdSnap = try await expensesService.createBudgetSnapshot(request: req)

            for var item in template.items {
                item.dropPercentageUnlessItGivesTheAmount(on: createdSnap.netSalary, within: 0.01)
                _ = try await expensesService.createPlanItem(payload: item.request(snapshotId: createdSnap.id))
            }
            await load(force: true)
            notifyDataDidChange()
        } catch {
            self.errorMessage = error.localizedDescription
            await load(force: true)
        }
    }
  }

  func deleteCurrentSnapshot() {
      guard let selectedMonthSnapshotIndex else {
          errorMessage = "No monthly plan exists for the selected month."
          return
      }

      let snapshotId = monthlySnapshots[selectedMonthSnapshotIndex].id
      monthlySnapshots.remove(at: selectedMonthSnapshotIndex)

      if monthlySnapshots.isEmpty {
          selectedMonthStart = calendar.startOfMonth(for: now())
      } else {
          selectedMonthStart = monthlySnapshots.last?.monthStart ?? calendar.startOfMonth(for: now())
      }

      Task {
          do {
              try await expensesService.deleteSnapshot(snapshotId: snapshotId.uuidString)
              await load(force: true)
              notifyDataDidChange()
          } catch {
              self.errorMessage = error.localizedDescription
              await load(force: true)
          }
      }
  }

  /// The salary goes along as the server has it now, not as the planner shows it.
  func updateTargetShares(_ shares: [BudgetPillar: Double]) async throws {
    guard !isSavingBudget else { throw NetSalaryUpdateError.notSaved }
    isSavingBudget = true
    defer { isSavingBudget = false }

    let month = selectedMonthStart
    let targetShares = Dictionary(uniqueKeysWithValues: normalizeShares(shares).map { ($0.key.rawValue, $0.value) })
    let budget = try await lookUpBudgetToSave(on: month)
    defer { reloadChangedBudget() }
    do {
      try await writeBudget(budget?.netSalary ?? 0, shares: targetShares, currency: nil, on: month, over: budget)
    } catch {
      throw NetSalaryUpdateError.notSaved
    }
  }

  /// Updates the household partner profile. `defaultSharePercent` is nil when
  /// the user has not set a default split, which clears it server-side rather
  /// than storing zero.
  func updateHouseholdPartner(name: String?, defaultSharePercent: Double?) {
    Task {
      do {
        let partner = try await expensesService.updateHouseholdPartner(
          payload: HouseholdPartnerProfileRequest(
            displayName: name,
            defaultUserSharePercent: defaultSharePercent
          )
        )
        self.partnerDisplayName = partner.displayName ?? "Partner"
        self.householdDefaultSharePercent = partner.defaultUserSharePercent
      } catch {
        self.errorMessage = error.localizedDescription
        await load(force: true)
      }
    }
  }

  func addOrUpdatePlanItem(_ draft: BudgetPlanItemDraft) {
    let title = String(draft.title).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      errorMessage = "Planned item needs a name."
      return
    }

    let plannedAmount = max(draft.plannedAmount, 0)
    // The item as loaded, with the fields the form does not show. Saving
    // without it would clear them.
    let loadedItem = draft.itemID.flatMap { itemID in
      monthlySnapshots.lazy.flatMap(\.items).first { $0.id == itemID }
    }
    guard draft.itemID == nil || loadedItem != nil else {
      errorMessage = String(localized: "This plan item could not be found. Refresh and try again.")
      return
    }
    Task {
      do {
        let snapshot = try await ensureSnapshotExistsForSelectedMonth()
        let targetSnapshotID = snapshot.id
        guard monthlySnapshots.contains(where: { $0.id == targetSnapshotID }) else {
          throw NSError(
            domain: "BudgetPlannerViewModel",
            code: 1003,
            userInfo: [NSLocalizedDescriptionKey: "Could not resolve selected month snapshot."]
          )
        }
        let snapshotId = snapshot.id

        if let placeholderItemID = draft.placeholderItemID {
          cancelPlanItemDraft(draft)
          logger.debug("Removed placeholder planned item id=\(placeholderItemID.uuidString, privacy: .public)")
        }

        if var item = loadedItem {
          let itemID = item.id
          logger.debug("Attempting plan item update id=\(itemID.uuidString, privacy: .public)")
          // A typed amount is meant exactly; one left as it was may be the
          // percentage's amount rounded to the cent.
          let isTyped = plannedAmount != item.plannedAmount
          item.plannedAmount = plannedAmount
          item.dropPercentageUnlessItGivesTheAmount(on: snapshot.netSalary, within: isTyped ? 0.000_001 : 0.01)
          item.title = title
          item.pillar = draft.pillar
          item.categoryId = draft.categoryId
          item.splitMode = draft.splitMode
          item.userSharePercent = draft.userSharePercent
          let req = item.request(snapshotId: snapshotId.uuidString)
          let updated = try await expensesService.updatePlanItem(itemId: itemID.uuidString, payload: req)
          if let mapped = mapPlanItemResponse(updated),
             let snapshotIndex = monthlySnapshots.firstIndex(where: { $0.id == targetSnapshotID }),
             let existingIndex = monthlySnapshots[snapshotIndex].items.firstIndex(where: { $0.id == itemID }) {
            monthlySnapshots[snapshotIndex].items[existingIndex] = mapped
          }
          logger.debug("Plan item update succeeded id=\(itemID.uuidString, privacy: .public)")
        } else {
          logger.debug("Attempting plan item create")
          let req = BudgetPlanItemRequest(
            snapshotId: snapshotId.uuidString,
            title: title,
            plannedAmount: plannedAmount,
            pillar: draft.pillar,
            categoryId: draft.categoryId,
            splitMode: draft.splitMode,
            userSharePercent: draft.userSharePercent
          )
          let created = try await expensesService.createPlanItem(payload: req)
          if let mapped = mapPlanItemResponse(created) {
            guard let snapshotIndex = monthlySnapshots.firstIndex(where: { $0.id == targetSnapshotID }) else {
              throw NSError(
                domain: "BudgetPlannerViewModel",
                code: 1004,
                userInfo: [NSLocalizedDescriptionKey: "Could not resolve selected month snapshot after create."]
              )
            }
            monthlySnapshots[snapshotIndex].items.removeAll {
              if let placeholderItemID = draft.placeholderItemID {
                return $0.id == placeholderItemID
              }
              return false
            }
            monthlySnapshots[snapshotIndex].items.append(mapped)
          }
          logger.debug("Plan item create succeeded id=\(created.id, privacy: .public)")
        }

        guard let finalSnapshotIndex = monthlySnapshots.firstIndex(where: { $0.id == targetSnapshotID }) else {
          throw NSError(
            domain: "BudgetPlannerViewModel",
            code: 1005,
            userInfo: [NSLocalizedDescriptionKey: "Could not resolve selected month snapshot after save."]
          )
        }
        monthlySnapshots[finalSnapshotIndex].items.sort {
          if $0.pillar == $1.pillar {
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
          }
          return $0.pillar.rawValue < $1.pillar.rawValue
        }
        await load(force: true)
        notifyDataDidChange()
      } catch {
        let message = "Could not save planned item: \(error.localizedDescription)"
        self.errorMessage = message
        logger.error("Plan item save failed: \(error.localizedDescription, privacy: .private)")
        await load(force: true)
        self.errorMessage = message
      }
    }
  }

  func removePlanItem(_ itemID: UUID) {
    guard let selectedMonthSnapshot else { return }
    let targetSnapshotID = selectedMonthSnapshot.id
    let removedItems = selectedMonthSnapshot.items
    guard let snapshotIndex = monthlySnapshots.firstIndex(where: { $0.id == targetSnapshotID }) else { return }
    monthlySnapshots[snapshotIndex].items.removeAll { $0.id == itemID }
    Task {
        do {
            try await expensesService.deletePlanItem(itemId: itemID.uuidString)
            await load(force: true)
            notifyDataDidChange()
        } catch {
            if let rollbackSnapshotIndex = monthlySnapshots.firstIndex(where: { $0.id == targetSnapshotID }) {
              monthlySnapshots[rollbackSnapshotIndex].items = removedItems
            }
            self.errorMessage = error.localizedDescription
            await load(force: true)
        }
    }
  }

  func recordExpense(_ draft: BudgetActivityDraft) {
    guard let prepared = prepareNewExpense(draft) else { return }
    Task {
      _ = await persistExpense(prepared)
    }
  }

  @discardableResult
  func recordExpenseAndWait(_ draft: BudgetActivityDraft) async -> Bool {
    guard let prepared = prepareNewExpense(draft) else { return false }
    return await persistExpense(prepared)
  }

  @discardableResult
  func updateExpenseAndWait(expenseID: UUID, _ draft: BudgetActivityDraft) async -> Bool {
    guard let original = activities.first(where: { $0.id == expenseID }) else {
      errorMessage = String(localized: "This expense could not be found. Refresh and try again.")
      return false
    }
    guard let prepared = prepareExpenseForSave(draft.keepingHiddenFields(of: original)) else { return false }
    return await persistExpenseUpdate(expenseID: expenseID, prepared: prepared)
  }

  /// False when the delete failed: the expense is back and `errorMessage` says why.
  func removeExpense(_ expenseID: UUID) async -> Bool {
    guard let removedIndex = activities.firstIndex(where: { $0.id == expenseID }) else { return true }
    let removedActivity = activities.remove(at: removedIndex)
    do {
      try await expensesService.deleteExpense(expenseId: expenseID.uuidString)
      await load(force: true)
      notifyDataDidChange()
      return true
    } catch {
      activities.removeAll { $0.id == removedActivity.id }
      activities.insert(removedActivity, at: min(removedIndex, activities.count))
      activities.sort { $0.occurredOn > $1.occurredOn }
      // After the reload, which clears the message.
      await load(force: true)
      self.errorMessage = String(localized: "Could not delete expense: \(error.localizedDescription)")
      return false
    }
  }

  /// A new expense also takes the planner to its month. An edit does not: the
  /// log edits any month, and free users cannot pick their way back.
  private func prepareNewExpense(_ draft: BudgetActivityDraft) -> (title: String, draft: BudgetActivityDraft)? {
    guard let prepared = prepareExpenseForSave(draft) else { return nil }
    selectMonth(draft.occurredOn)
    return prepared
  }

  private func prepareExpenseForSave(_ draft: BudgetActivityDraft) -> (title: String, draft: BudgetActivityDraft)? {
    let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      errorMessage = "Spend entry needs a title."
      return nil
    }

    return (title: title, draft: draft)
  }

  private func persistExpense(_ prepared: (title: String, draft: BudgetActivityDraft)) async -> Bool {
    do {
      logger.debug("Attempting expense create")

      let req = ExpenseRequest(
        title: prepared.title,
        amount: max(prepared.draft.amount, 0),
        pillar: prepared.draft.pillar,
        occurredOn: self.dayString(from: prepared.draft.occurredOn),
        linkedPlanItemId: prepared.draft.linkedPlanItemID?.uuidString,
        categoryId: prepared.draft.categoryId,
        splitMode: prepared.draft.splitMode,
        userSharePercent: prepared.draft.userSharePercent,
        foreignAmount: prepared.draft.foreignAmount,
        foreignCurrency: prepared.draft.foreignCurrency,
        exchangeRate: prepared.draft.exchangeRate,
        notes: prepared.draft.notes,
        receiptMetadata: prepared.draft.receiptMetadata
      )
      let created = try await expensesService.createExpense(request: req)
      if let mapped = mapExpenseResponse(created) {
        activities.removeAll { $0.id == mapped.id }
        activities.insert(mapped, at: 0)
        activities.sort { $0.occurredOn > $1.occurredOn }
      }

      logger.debug("Expense create succeeded id=\(created.id, privacy: .public)")
      noteExpenseAddedForReviewPrompt()
      await load(force: true)
      notifyDataDidChange()
      return true
    } catch {
      let message = String(localized: "Could not record spend: \(error.localizedDescription)")
      self.errorMessage = message
      logger.error("Expense create failed: \(error.localizedDescription, privacy: .private)")
      return false
    }
  }

  /// A hand-entered expense is one of the success moments the review prompt counts.
  private func noteExpenseAddedForReviewPrompt() {
    let coordinator = Container.shared.reviewPromptCoordinator()
    Task {
      let userID = await Container.shared.authSessionStore().currentUserID
      guard !userID.isEmpty else { return }
      coordinator.recordSuccessfulAdd(.expense, userID: userID)
    }
  }

  private func persistExpenseUpdate(
    expenseID: UUID,
    prepared: (title: String, draft: BudgetActivityDraft)
  ) async -> Bool {
    do {
      let req = ExpenseRequest(
        title: prepared.title,
        amount: max(prepared.draft.amount, 0),
        pillar: prepared.draft.pillar,
        occurredOn: self.dayString(from: prepared.draft.occurredOn),
        linkedPlanItemId: prepared.draft.linkedPlanItemID?.uuidString,
        categoryId: prepared.draft.categoryId,
        splitMode: prepared.draft.splitMode,
        userSharePercent: prepared.draft.userSharePercent,
        foreignAmount: prepared.draft.foreignAmount,
        foreignCurrency: prepared.draft.foreignCurrency,
        exchangeRate: prepared.draft.exchangeRate,
        notes: prepared.draft.notes,
        receiptMetadata: prepared.draft.receiptMetadata
      )
      let updated = try await expensesService.updateExpense(expenseId: expenseID.uuidString, payload: req)
      if let mapped = mapExpenseResponse(updated) {
        activities.removeAll { $0.id == mapped.id }
        activities.insert(mapped, at: 0)
        activities.sort { $0.occurredOn > $1.occurredOn }
      }
      await load(force: true)
      notifyDataDidChange()
      return true
    } catch {
      let message = "Could not update expense: \(error.localizedDescription)"
      self.errorMessage = message
      return false
    }
  }

  func items(for pillar: BudgetPillar, monthStart: Date? = nil) -> [BudgetPlanItem] {
    let month = monthStart ?? selectedMonthStart
    guard let snapshot = snapshot(for: month) else { return [] }
    return snapshot.items.filter { $0.pillar == pillar }
  }

  func actualAmount(for item: BudgetPlanItem, monthStart: Date? = nil) -> Double {
    let month = monthStart ?? selectedMonthStart
    return activitiesForMonth(month)
      .filter { activity in
        if let linkedPlanItemID = activity.linkedPlanItemID {
          return linkedPlanItemID == item.id
        }

        return activity.pillar == item.pillar
          && activity.title.normalizedBudgetKey == item.title.normalizedBudgetKey
      }
      .reduce(0) { $0 + $1.amount }
  }

  func actualTotal(for pillar: BudgetPillar, monthStart: Date) -> Double {
    activitiesForMonth(monthStart)
      .filter { $0.pillar == pillar }
      .reduce(0) { $0 + $1.amount }
  }

  func actualTotal(for monthStart: Date) -> Double {
    activitiesForMonth(monthStart)
      .reduce(0) { $0 + $1.amount }
  }

  func plannedTotal(for pillar: BudgetPillar, monthStart: Date) -> Double {
    items(for: pillar, monthStart: monthStart)
      .reduce(0) { $0 + $1.plannedAmount }
  }

  func targetAmount(for pillar: BudgetPillar, monthStart: Date) -> Double {
    guard let snapshot = snapshot(for: monthStart) else { return 0 }
    return snapshot.netSalary * (snapshot.targetShares[pillar] ?? pillar.defaultTargetShare)
  }

  private func ensureSnapshotExistsForSelectedMonth() async throws -> MonthlyBudgetSnapshot {
    if let existing = snapshot(for: selectedMonthStart) {
      return existing
    }

    let monthStart = calendar.startOfMonth(for: selectedMonthStart)
    let template = monthlySnapshots.last ?? MonthlyBudgetSnapshot(
      monthStart: monthStart,
      netSalary: 0,
      targetShares: BudgetPillar.defaultShares,
      items: []
    )

    var targetSharesRequest: [String: Double] = [:]
    for (key, value) in template.targetShares {
      targetSharesRequest[key.rawValue] = value
    }

    logger.debug("Creating missing snapshot for month=\(self.dayString(from: monthStart), privacy: .public)")
    let created = try await expensesService.createBudgetSnapshot(
      request: BudgetSnapshotRequest(
        monthStart: self.dayString(from: monthStart),
        netSalary: template.netSalary,
        targetShares: targetSharesRequest
      )
    )

    guard let id = UUID(uuidString: created.id),
          let createdMonthStart = self.parseDayString(created.monthStart) else {
      throw NSError(
        domain: "BudgetPlannerViewModel",
        code: 1001,
        userInfo: [NSLocalizedDescriptionKey: "Server returned an invalid snapshot identifier."]
      )
    }

    let newSnapshot = MonthlyBudgetSnapshot(
      id: id,
      monthStart: createdMonthStart,
      netSalary: created.netSalary,
      targetShares: mapTargetShares(created.targetShares),
      items: [],
      currencyCode: created.currencyCode
    )
    monthlySnapshots.append(newSnapshot)
    monthlySnapshots.sort { $0.monthStart < $1.monthStart }
    selectedMonthStart = createdMonthStart
    return newSnapshot
  }

  func unplannedActual(for pillar: BudgetPillar, monthStart: Date) -> Double {
    let plannedItems = items(for: pillar, monthStart: monthStart)

    return activitiesForMonth(monthStart)
      .filter { activity in
        guard activity.pillar == pillar else { return false }

        if let linkedPlanItemID = activity.linkedPlanItemID {
          return !plannedItems.contains(where: { $0.id == linkedPlanItemID })
        }

        return !plannedItems.contains {
          $0.title.normalizedBudgetKey == activity.title.normalizedBudgetKey
        }
      }
      .reduce(0) { $0 + $1.amount }
  }

  private var selectedMonthSnapshotIndex: Int? {
    monthlySnapshots.firstIndex(where: {
      calendar.isDate($0.monthStart, equalTo: selectedMonthStart, toGranularity: .month)
    })
  }

  func snapshot(for monthStart: Date) -> MonthlyBudgetSnapshot? {
    monthlySnapshots.first {
      calendar.isDate($0.monthStart, equalTo: monthStart, toGranularity: .month)
    }
  }

  private func activitiesForMonth(_ monthStart: Date) -> [BudgetActivity] {
    activities.filter {
      calendar.isDate($0.occurredOn, equalTo: monthStart, toGranularity: .month)
    }
  }

  private static func makeAvailableMonths(
    snapshots: [MonthlyBudgetSnapshot],
    activities: [BudgetActivity],
    calendar: Calendar
  ) -> [Date] {
    var months: [Date] = snapshots.map { calendar.startOfMonth(for: $0.monthStart) }
    months.append(contentsOf: activities.map { calendar.startOfMonth(for: $0.occurredOn) })

    let deduped = Set(months)
    return deduped.sorted(by: >)
  }

  private func normalizeShares(_ shares: [BudgetPillar: Double]) -> [BudgetPillar: Double] {
    var sanitized = shares.reduce(into: [BudgetPillar: Double]()) { result, entry in
      result[entry.key] = max(entry.value, 0)
    }
    for pillar in BudgetPillar.standardPillars where sanitized[pillar] == nil {
      sanitized[pillar] = pillar.defaultTargetShare
    }
    let total = sanitized.values.reduce(0, +)

    guard total > 0 else { return BudgetPillar.defaultShares }

    return Dictionary(uniqueKeysWithValues: sanitized.map { key, value in
      (key, value / total)
    })
  }

  private func summaries(forYear year: Int) -> [BudgetMonthSummary] {
    monthlySummaries
      .filter { summary in
        calendar.component(.year, from: summary.monthStart) == year
      }
      .sorted { $0.monthStart < $1.monthStart }
  }

  private func mapMonthSummary(_ report: BudgetMonthSummaryResponse) -> BudgetMonthSummary? {
    guard let monthStart = self.parseDayString(report.monthStart) else { return nil }

    return BudgetMonthSummary(
      monthStart: monthStart,
      planned: report.planned,
      actual: report.actual,
      salary: report.salary,
      myPlanned: report.myPlanned,
      partnerPlanned: report.partnerPlanned,
      myActual: report.myActual,
      partnerActual: report.partnerActual,
      pillarActuals: mapPillarValues(report.pillarActuals),
      pillarPlans: mapPillarValues(report.pillarPlans),
      myPillarActuals: mapPillarValues(report.myPillarActuals),
      partnerPillarActuals: mapPillarValues(report.partnerPillarActuals),
      myPillarPlans: mapPillarValues(report.myPillarPlans),
      partnerPillarPlans: mapPillarValues(report.partnerPillarPlans)
    )
  }

  private func mapPillarValues(_ values: [String: Double]) -> [BudgetPillar: Double] {
    var mapped: [BudgetPillar: Double] = [:]
    for (key, value) in values {
      if let pillar = BudgetPillar(rawValue: key) {
        mapped[pillar] = value
      }
    }
    return mapped
  }

  private func mapTargetShares(_ values: [String: Double]) -> [BudgetPillar: Double] {
    var mapped = BudgetPillar.defaultShares
    for (key, value) in values {
      if let pillar = BudgetPillar(rawValue: key) {
        mapped[pillar] = value
      }
    }
    return mapped
  }

  private func mapSnapshotResponse(
    _ snapshot: BudgetSnapshotResponse,
    existingItems: [BudgetPlanItem]
  ) -> MonthlyBudgetSnapshot {
    MonthlyBudgetSnapshot(
      id: UUID(uuidString: snapshot.id) ?? UUID(),
      monthStart: parseDayString(snapshot.monthStart) ?? selectedMonthStart,
      netSalary: snapshot.netSalary,
      targetShares: mapTargetShares(snapshot.targetShares),
      items: existingItems,
      currencyCode: snapshot.currencyCode
    )
  }

  private func mapSnapshots(
    snapshots: [BudgetSnapshotResponse],
    items: [BudgetPlanItemResponse],
    categories: [ExpenseCategoryResponse]
  ) -> [MonthlyBudgetSnapshot] {
    let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
    let itemsBySnapshotId = Dictionary(grouping: items, by: \.snapshotId)

    return snapshots.compactMap { snapshot in
      guard let snapshotId = UUID(uuidString: snapshot.id),
            let monthStart = parseDayString(snapshot.monthStart) else {
        return nil
      }

      let mappedItems = (itemsBySnapshotId[snapshot.id] ?? []).compactMap { item in
        mapPlanItemResponse(item, categoryName: item.categoryId.flatMap { categoryNames[$0] })
      }
      .sorted {
        if $0.pillar == $1.pillar {
          return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        return $0.pillar.rawValue < $1.pillar.rawValue
      }

      return MonthlyBudgetSnapshot(
        id: snapshotId,
        monthStart: monthStart,
        netSalary: snapshot.netSalary,
        targetShares: mapTargetShares(snapshot.targetShares),
        items: mappedItems,
        currencyCode: snapshot.currencyCode
      )
    }
    .sorted { $0.monthStart < $1.monthStart }
  }

  private func mapYearSummary(_ report: BudgetYearSummaryResponse) -> BudgetYearSummary {
    BudgetYearSummary(
      year: report.year,
      planned: report.planned,
      actual: report.actual,
      salary: report.salary,
      myPlanned: report.myPlanned,
      partnerPlanned: report.partnerPlanned,
      myActual: report.myActual,
      partnerActual: report.partnerActual
    )
  }

  private func mapPlanItemResponse(_ item: BudgetPlanItemResponse) -> BudgetPlanItem? {
    mapPlanItemResponse(item, categoryName: item.categoryId.flatMap { catId in
      categories.first(where: { $0.id == catId })?.name
    })
  }

  private func mapPlanItemResponse(_ item: BudgetPlanItemResponse, categoryName: String?) -> BudgetPlanItem? {
    guard let itemID = UUID(uuidString: item.id) else { return nil }
    return BudgetPlanItem(
      id: itemID,
      title: item.title,
      plannedAmount: item.plannedAmount,
      pillar: item.pillar,
      categoryId: item.categoryId,
      categoryName: categoryName,
      splitMode: item.splitMode,
      userSharePercent: item.userSharePercent,
      targetType: item.targetType,
      incomePercentage: item.incomePercentage,
      thresholdOverride: item.thresholdOverride,
      allocationKind: item.allocationKind,
      reallocationEligible: item.reallocationEligible,
      destinationFinancialGoalId: item.destinationFinancialGoalId,
      destinationPortfolioListId: item.destinationPortfolioListId
    )
  }

  private func mapExpenseResponse(_ expense: ExpenseResponse) -> BudgetActivity? {
    guard let expenseID = UUID(uuidString: expense.id),
          let occurredOn = parseDayString(expense.occurredOn) else {
      return nil
    }

    return BudgetActivity(
      id: expenseID,
      title: expense.title,
      amount: expense.amount,
      pillar: expense.pillar,
      occurredOn: occurredOn,
      linkedPlanItemID: expense.linkedPlanItemId.flatMap(UUID.init(uuidString:)),
      categoryId: expense.categoryId,
      splitMode: expense.splitMode,
      userSharePercent: expense.userSharePercent,
      foreignAmount: expense.foreignAmount,
      foreignCurrency: expense.foreignCurrency,
      exchangeRate: expense.exchangeRate,
      notes: expense.notes,
      receiptMetadata: expense.receiptMetadata
    )
  }

  private func upsertSnapshot(_ snapshot: MonthlyBudgetSnapshot) {
    if let existingIndex = monthlySnapshots.firstIndex(where: { $0.id == snapshot.id }) {
      monthlySnapshots[existingIndex] = snapshot
    } else if let existingMonthIndex = monthlySnapshots.firstIndex(where: {
      calendar.isDate($0.monthStart, equalTo: snapshot.monthStart, toGranularity: .month)
    }) {
      monthlySnapshots[existingMonthIndex] = snapshot
    } else {
      monthlySnapshots.append(snapshot)
    }
    monthlySnapshots.sort { $0.monthStart < $1.monthStart }
  }

  private func notifyDataDidChange() {
    NotificationCenter.default.post(name: .budgetPlannerDataDidChange, object: nil)
  }

  private func parseDayString(_ value: String) -> Date? {
    let segments = value.split(separator: "-")
    guard segments.count == 3,
          let year = Int(segments[0]),
          let month = Int(segments[1]),
          let day = Int(segments[2]) else {
      return nil
    }
    return calendar.date(from: DateComponents(year: year, month: month, day: day))
  }

  private func dayString(from date: Date) -> String {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year,
          let month = components.month,
          let day = components.day else {
      return dateFormatter.string(from: date)
    }
    guard let normalizedDate = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
      return dateFormatter.string(from: date)
    }
    return dateFormatter.string(from: normalizedDate)
  }

  private func myPortion(of amount: Double, splitMode: ExpenseSplitMode, userSharePercent: Double) -> Double {
    switch splitMode {
    case .personal:
      return amount
    case .shared:
      return amount * (userSharePercent / 100)
    }
  }

  private func partnerPortion(of amount: Double, splitMode: ExpenseSplitMode, userSharePercent: Double) -> Double {
    amount - myPortion(of: amount, splitMode: splitMode, userSharePercent: userSharePercent)
  }

  private static func myPortion(of amount: Double, splitMode: ExpenseSplitMode, userSharePercent: Double) -> Double {
    switch splitMode {
    case .personal:
      return amount
    case .shared:
      return amount * (userSharePercent / 100)
    }
  }

  private static func partnerPortion(of amount: Double, splitMode: ExpenseSplitMode, userSharePercent: Double) -> Double {
    amount - myPortion(of: amount, splitMode: splitMode, userSharePercent: userSharePercent)
  }

  private static func resolvedPillars(
    snapshot: MonthlyBudgetSnapshot,
    activities: [BudgetActivity]
  ) -> [BudgetPillar] {
    var pillars = Set(BudgetPillar.standardPillars)
    pillars.formUnion(snapshot.targetShares.keys)
    pillars.formUnion(snapshot.items.map(\.pillar))
    pillars.formUnion(activities.map(\.pillar))
    return BudgetPillar.sortedForDisplay(pillars)
  }
}

extension BudgetPlannerViewModel: ReceiptBudgetProviding {
  func knownBudgetCurrency(on date: Date) -> String? {
    guard let budget = snapshot(for: date), !uncertainCurrencies.contains(budget.id) else { return nil }
    return MoneyFormatter.resolvedCode(budget.currencyCode)
  }

  func lookUpBudgetCurrency(on date: Date, fresh: Bool) async throws -> String? {
    if !fresh, let known = knownBudgetCurrency(on: date) { return known }
    return try await lookUpBudget(on: date)?.currencyCode
  }

  private func lookUpBudget(on date: Date) async throws -> BudgetSnapshotResponse? {
    let service = expensesService
    let writes = budgetWrites
    let budget = try await withTimeLimit(.seconds(5)) {
      try await MonthBudget(service: service).snapshot(on: date)
    }
    if let budget, writes == budgetWrites { refreshCachedBudget(from: budget) }
    return budget
  }

  func changeBudgetCurrency(on date: Date, to currency: String) async throws -> String? {
    let service = expensesService
    budgetWrites += 1
    defer { budgetWrites += 1 }
    do {
      let budget = try await withTimeLimit(.seconds(10)) {
        try await MonthBudget(service: service).changeCurrency(on: date, to: currency)
      }
      if let budget {
        refreshCachedBudget(from: budget)
        notifyDataDidChange()
      }
      return budget?.currencyCode
    } catch {
      if let budget = snapshot(for: date) ?? monthlySnapshots.last { uncertainCurrencies.insert(budget.id) }
      throw error
    }
  }

  /// It can be another month's than the one that was asked for. One the planner
  /// has not loaded is left to the next load.
  private func refreshCachedBudget(from budget: BudgetSnapshotResponse) {
    guard let monthStart = parseDayString(budget.monthStart), snapshot(for: monthStart) != nil else { return }
    cacheBudget(budget)
  }

  /// All of it: a currency never goes with an amount from another answer.
  private func cacheBudget(_ budget: BudgetSnapshotResponse) {
    var mapped = mapSnapshotResponse(budget, existingItems: [])
    if let cached = snapshot(for: mapped.monthStart), cached.id == mapped.id { mapped.items = cached.items }
    upsertSnapshot(mapped)
    uncertainCurrencies.remove(mapped.id)
  }
}

extension BudgetPlannerViewModel: MonthlyBudgetStore {
  func shownBudget(on month: Date) -> ShownBudget? {
    if let own = snapshot(for: month) {
      return knownBudgetCurrency(on: month).map {
        ShownBudget(id: own.id.uuidString.lowercased(), currency: $0, netSalary: own.netSalary)
      }
    }
    guard hasLoadedOnce else { return nil }
    guard let latest = monthlySnapshots.last else { return ShownBudget(id: nil, currency: "USD", netSalary: 0) }
    return knownBudgetCurrency(on: latest.monthStart).map { ShownBudget(id: nil, currency: $0, netSalary: 0) }
  }

  func lookUpShownBudget(on month: Date) async throws -> ShownBudget {
    ShownBudget(try await lookUpBudget(on: month), on: month)
  }

  /// Nothing is sent unless the server still has the budget that was `shown`.
  func updateNetSalary(
    _ amount: Double, currency: String?, on month: Date, replacing shown: ShownBudget
  ) async throws -> NetSalaryUpdate {
    guard !isSavingBudget else { throw NetSalaryUpdateError.notSaved }
    isSavingBudget = true
    defer { isSavingBudget = false }

    let budget = try await lookUpBudgetToSave(on: month)
    let now = ShownBudget(budget, on: month)
    guard now == shown else {
      reloadChangedBudget()
      return .changedElsewhere(now)
    }

    do {
      // A new budget is made in the currency the sheet shows.
      let sent = now.id == nil ? currency ?? now.currency : currency
      try await writeBudget(max(amount, 0), currency: sent, on: month, over: budget)
    } catch {
      // The answer can have been lost after the change was stored.
      if currency != nil, let budget = snapshot(for: month) { uncertainCurrencies.insert(budget.id) }
      reloadChangedBudget()
      throw NetSalaryUpdateError.notSaved
    }
    // The budget is saved, whatever becomes of the rest.
    reloadChangedBudget()
    return .saved
  }

  /// The budget to save over. Throws `notSaved` when the user signed out during
  /// the lookup: the save would go to whoever is signed in now. The write has to
  /// follow without another wait.
  private func lookUpBudgetToSave(on month: Date) async throws -> BudgetSnapshotResponse? {
    let userID = await signedInUserID()
    let budget: BudgetSnapshotResponse?
    do {
      budget = try await lookUpBudget(on: month)
    } catch {
      throw NetSalaryUpdateError.lookupFailed
    }
    guard !userID.isEmpty, await signedInUserID() == userID else { throw NetSalaryUpdateError.notSaved }
    return budget
  }

  /// `budget` has to be fresh from `lookUpBudgetToSave(on:)`. Without `shares` it keeps its own.
  private func writeBudget(
    _ netSalary: Double, shares: [String: Double]? = nil, currency: String?, on month: Date, over budget: BudgetSnapshotResponse?
  ) async throws {
    let service = expensesService
    budgetWrites += 1
    defer { budgetWrites += 1 }
    let saved = try await withTimeLimit(.seconds(10)) {
      try await service.saveBudget(netSalary, shares: shares, currency: currency, on: month, over: budget)
    }
    if let currency, MoneyFormatter.resolvedCode(saved.currencyCode) != currency {
      throw MonthBudget.CurrencyNotChanged()
    }
    cacheBudget(saved)
  }

  private func reloadChangedBudget() {
    notifyDataDidChange()
    Task { await load(force: true) }
  }
}

private extension Calendar {
  func startOfMonth(for date: Date) -> Date {
    self.date(from: dateComponents([.year, .month], from: date)) ?? startOfDay(for: date)
  }
}

private extension String {
  var normalizedBudgetKey: String {
    String(self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}

extension Notification.Name {
  static let budgetPlannerDataDidChange = Notification.Name("budgetPlannerDataDidChange")
}
