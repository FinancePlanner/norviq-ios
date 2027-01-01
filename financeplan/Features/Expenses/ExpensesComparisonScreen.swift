import Charts
import SwiftUI
import StockPlanShared

struct ExpensesComparisonScreen: View {
  @State private var reportsViewModel = ReportsViewModel()
  @State private var dashboardPrefs = ReportsDashboardPreferences()
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(AppLanguage.storageKey) private var appLanguageRawValue = AppLanguage.english.rawValue
  @State private var selectedTab: ReportTab = .overview
  @State private var showingCustomize = false

  private var appLanguage: AppLanguage {
    AppLanguage.from(appLanguageRawValue)
  }

  private var isShowingLoadingState: Bool {
    reportsViewModel.isLoading &&
      reportsViewModel.portfolioStatistics == nil &&
      reportsViewModel.latestMonthSummary == nil
  }

  private var loadErrorMessage: String? {
    guard reportsViewModel.monthlySummaries.isEmpty else { return nil }
    return reportsViewModel.errorMessage
  }

  private var shouldShowEmptyState: Bool {
    !reportsViewModel.isLoading && reportsViewModel.monthlySummaries.isEmpty
  }

  private var visibleCards: [ReportCard] {
    dashboardPrefs.visibleCards.filter { cardMatchesSelectedTab($0) }
  }

  enum ReportTab: String, CaseIterable {
    case overview = "Overview"
    case portfolio = "Portfolio"
    case spending = "Spending"
    case trends = "Trends"
    
    var title: String {
      switch self {
      case .overview: return String(localized: "Overview")
      case .portfolio: return String(localized: "Portfolio")
      case .spending: return String(localized: "Spending")
      case .trends: return String(localized: "Trends")
      }
    }

    var icon: String {
      switch self {
      case .overview: return "chart.bar.fill"
      case .portfolio: return "briefcase.fill"
      case .spending: return "creditcard.fill"
      case .trends: return "chart.line.uptrend.xyaxis"
      }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      VigilPageHeader(
        watch: .reports,
        title: "Reports"
      )
      .padding(.horizontal, 16)
      .padding(.top, 8)

      tabPicker

      ScrollView {
        ReportContentView(
            isShowingLoadingState: isShowingLoadingState,
            loadErrorMessage: loadErrorMessage,
            shouldShowEmptyState: shouldShowEmptyState,
            cards: visibleCards,
            caption: selectedTab == .spending ? reportsViewModel.latestMonthSummary.map { Self.monthText($0, today: .now) } : nil,
            onRetry: retryLoad,
            cardContent: cardView(for:)
          )
          .padding(.horizontal, 16)
          .padding(.vertical, 20)
          .accessibilityIdentifier("reports.scrollContent")
          // Center the reports column on iPad instead of stretching edge-to-edge (Guideline 4).
          .maxContentWidth(regularSizeClass: ContentWidth.dense)
        }
    }
    .vigilScreenBackground()
    .vigilNavigationTitle(LocalizedStringKey("Reports"))
    .qScope(.reports)
    .vigilInlineNavigationBar()
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        NavigationLink {
          AdvancedReportingScreen()
        } label: {
          Label("Reporting Center", systemImage: "doc.richtext")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("Open Reporting Center")
        Button {
          showingCustomize = true
        } label: {
          Image(systemName: "slider.horizontal.3")
        }
.buttonStyle(.borderedProminent)
        .accessibilityIdentifier("reports.customizeButton")
      }
    }
    .refreshable {
      await reloadReports(force: true)
    }
    .task {
      await initialLoad()
    }
    .onReceive(NotificationCenter.default.publisher(for: .budgetPlannerDataDidChange)) { _ in
      Task { await reloadReports(force: true) }
    }
    .sheet(isPresented: $showingCustomize) {
      CustomizeDashboardSheet(preferences: dashboardPrefs)
    }
  }

  private var tabPicker: some View {
    Picker("Report Section", selection: $selectedTab) {
      ForEach(ReportTab.allCases, id: \.self) { tab in
        Label(tab.title, systemImage: tab.icon).tag(tab)
      }
    }
    .pickerStyle(.segmented)
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  @ViewBuilder
  private func cardView(for card: ReportCard) -> some View {
    switch card {
    case .netWorth:
      NetWorthHeroCard(stats: reportsViewModel.portfolioStatistics)
    case .quickStats:
      if let summary = reportsViewModel.latestMonthSummary {
        QuickStatsCard(summary: summary, stats: reportsViewModel.portfolioStatistics)
      }
    case .insights:
      SmartInsightsCard(summary: reportsViewModel.latestMonthSummary, stats: reportsViewModel.portfolioStatistics)
    case .performance:
      PerformanceBreakdownCard(stats: reportsViewModel.portfolioStatistics)
    case .allocation:
      AllocationInsightsSection(stats: reportsViewModel.portfolioStatistics)
    case .spending:
      if let month = reportsViewModel.latestMonthSummary {
        CategoryBarsCard(
          month: month,
          categories: reportsViewModel.latestCategorySpending,
          isLoading: reportsViewModel.isLoadingSpending,
          shared: reportsViewModel.hasPartner ? reportsViewModel.latestShared : nil,
          partnerName: reportsViewModel.partnerName
        )
      }
    case .budget:
      if let month = reportsViewModel.latestMonthSummary {
        PlannedAndSpentCard(month: month, onOpenBudget: openBudget)
      }
    case .savings:
      if let month = reportsViewModel.latestMonthSummary {
        BudgetUseCard(month: month, onOpenBudget: openBudget)
      }
    case .household:
      if reportsViewModel.hasPartnerHistory {
        HouseholdSplitComparisonCard(
          summaries: reportsViewModel.monthlySummaries,
          partnerName: reportsViewModel.partnerDisplayName
        )
      }
    case .cashFlow:
      CashFlowAnalysisCard(points: reportsViewModel.cashFlow)
    }
  }

  /// The shell lands on Budget, as from a notification, at the report's month.
  private func openBudget() {
    NotificationCenter.default.post(
      name: .openBudgetFromPushNotification, object: reportsViewModel.latestMonthSummary?.monthStart)
  }

  private func initialLoad() async {
    await reloadReports(force: true)
  }

  private func reloadReports(force: Bool = false) async {
    await reportsViewModel.load(force: force)
  }

  private func retryLoad() {
    Task { await reloadReports(force: true) }
  }

  /// "December 2026, day 12 of 31"; a month that has ended has only its name.
  static func monthText(_ month: BudgetMonthSummary, today: Date) -> String {
    let pace = BudgetPace(monthStart: month.monthStart, today: today)
    guard let day = pace.day else { return month.longLabel }
    return month.longLabel + ", " + String(localized: "day \(day) of \(pace.daysInMonth)")
  }

  private func cardMatchesSelectedTab(_ card: ReportCard) -> Bool {
    switch selectedTab {
    case .overview:
      return isOverviewCard(card)
    case .portfolio:
      return isPortfolioCard(card)
    case .spending:
      return isSpendingCard(card)
    case .trends:
      return isTrendsCard(card)
    }
  }

  private func isOverviewCard(_ card: ReportCard) -> Bool {
    [.netWorth, .quickStats, .insights].contains(card)
  }
  
  private func isPortfolioCard(_ card: ReportCard) -> Bool {
    [.netWorth, .performance, .allocation].contains(card)
  }
  
  private func isSpendingCard(_ card: ReportCard) -> Bool {
    [.spending, .budget, .savings].contains(card)
  }
  
  private func isTrendsCard(_ card: ReportCard) -> Bool {
    [.household, .cashFlow].contains(card)
  }
}

private struct ReportCardsSection<Content: View>: View {
  let cards: [ReportCard]
  let content: (ReportCard) -> Content

  var body: some View {
    ForEach(cards) { card in
      content(card)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
  }
}

private struct ReportContentView<CardContent: View>: View {
  let isShowingLoadingState: Bool
  let loadErrorMessage: String?
  let shouldShowEmptyState: Bool
  let cards: [ReportCard]
  /// The month the cards are about, when they do not say it themselves.
  let caption: String?
  let onRetry: () -> Void
  let cardContent: (ReportCard) -> CardContent

  var body: some View {
    // Lazy: report cards are heavy (charts) and ReportCardsSection is a bare
    // ForEach, so it flattens into this stack and cards build as they scroll in.
    LazyVStack(spacing: caption == nil ? 24 : 28) {
      if isShowingLoadingState {
        ProgressView()
          .padding(.top, 40)
      } else if let loadErrorMessage {
        ErrorRetryView(message: loadErrorMessage, onRetry: onRetry)
      } else if shouldShowEmptyState {
        EmptyStateView(
          icon: "chart.pie",
          title: "No expenses logged yet",
          message: "Log your first expense. Reports appear once spending is recorded.",
          usesBrandIcon: true
        )
      } else {
        if let caption {
          Text(verbatim: caption)
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, -16)
        }
        ReportCardsSection(cards: cards, content: cardContent)
      }
    }
  }
}

// MARK: - Customize Dashboard Sheet

private struct CustomizeDashboardSheet: View {
  @Bindable var preferences: ReportsDashboardPreferences
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  
  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(preferences.cardOrder) { card in
            HStack(spacing: 12) {
              Image(systemName: card.icon)
                .foregroundStyle(preferences.hiddenCards.contains(card) ? Color.secondary : Color.blue)
                .frame(width: 24)
              
              Text(verbatim: card.title)
                .foregroundStyle(preferences.hiddenCards.contains(card) ? .secondary : .primary)
              
              Spacer()
              
              Button {
                withAnimation(AppMotion.state) {
                  preferences.toggleCard(card)
                }
              } label: {
                Image(systemName: preferences.hiddenCards.contains(card) ? "eye.slash" : "eye")
                  .foregroundStyle(preferences.hiddenCards.contains(card) ? Color.secondary : Color.blue)
              }
              .buttonStyle(.bordered)
            }
          }
          .onMove { source, destination in
            preferences.moveCard(from: source, to: destination)
          }
        } header: {
          Text("Drag to reorder, tap eye to show/hide")
        }
        
        Section {
          Button("Reset to Default") {
            withAnimation(AppMotion.state) {
              preferences.resetToDefault()
            }
          }
          .foregroundStyle(AppTheme.Colors.danger)
        }
      }
      .navigationTitle("Customize Dashboard")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          EditButton()
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
  }
}

// MARK: - Net Worth Hero

private struct NetWorthHeroCard: View {
  let stats: ImportedStocksStatisticsDTO?
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    GlassCard(cornerRadius: 24) {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text("TOTAL NET WORTH")
              .typography(.nano, weight: .bold)
              .tracking(1.5)
              .foregroundStyle(AppTheme.Colors.secondaryTint(for: colorScheme))

            Text((stats?.totalMarketValue ?? 0).formatted(.currency(code: "USD")))
              .font(.largeTitle.bold()).fontDesign(.rounded)
          }
          Spacer()
          Image(systemName: "dollarsign.circle.fill")
            .font(.title)
            .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
        }

        Divider().opacity(0.1)

        HStack(spacing: 20) {
          VStack(alignment: .leading, spacing: 4) {
            Text("UNREALIZED P&L")
              .typography(.nano, weight: .bold)
              .foregroundStyle(.secondary)
            Text((stats?.totalUnrealizedPnl ?? 0).formatted(.currency(code: "USD")))
              .font(.headline)
              .foregroundStyle((stats?.totalUnrealizedPnl ?? 0) >= 0 ? AppTheme.Colors.gain : AppTheme.Colors.loss)
          }

          VStack(alignment: .leading, spacing: 4) {
            Text("POSITIONS")
              .typography(.nano, weight: .bold)
              .foregroundStyle(.secondary)
            Text("\(stats?.totalPositions ?? 0)")
              .font(.headline)
          }
        }
      }
      .padding(20)
    }
  }
}

private struct HouseholdSplitComparisonCard: View {
  let summaries: [BudgetMonthSummary]
  let partnerName: String
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Monthly Split Comparison")
        .font(.title3.bold())

      GlassCard(cornerRadius: 20) {
        if summaries.isEmpty {
          ResearchPlaceholderCard(title: "No household data", bodyText: "Log shared expenses to compare your share with \(partnerName).")
        } else {
          VStack(alignment: .leading, spacing: 16) {
            Text("TOTAL VS ME VS \(partnerName.uppercased())")
              .typography(.nano, weight: .bold)
              .tracking(1.2)
              .foregroundStyle(.secondary)

            Chart {
              ForEach(summaries.prefix(6).reversed()) { summary in
                BarMark(
                  x: .value("Month", summary.shortLabel),
                  y: .value("Total", summary.actual)
                )
                .foregroundStyle(AppTheme.Colors.secondaryTint(for: colorScheme).opacity(0.35))
                .position(by: .value("Series", "Total"))

                BarMark(
                  x: .value("Month", summary.shortLabel),
                  y: .value("Me", summary.myActual)
                )
                .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
                .position(by: .value("Series", "Me"))

                BarMark(
                  x: .value("Month", summary.shortLabel),
                  y: .value("Partner", summary.partnerActual)
                )
                .foregroundStyle(AppTheme.Colors.success.opacity(0.85))
                .position(by: .value("Series", partnerName))
              }
            }
            .frame(minHeight: 220)

            HStack(spacing: 20) {
              legend(title: "Total", color: AppTheme.Colors.secondaryTint(for: colorScheme))
              legend(title: "Me", color: AppTheme.Colors.tint(for: colorScheme))
              legend(title: partnerName, color: AppTheme.Colors.success)
            }
            .font(.caption2.bold())
          }
          .padding(20)
        }
      }
    }
  }

  private func legend(title: String, color: Color) -> some View {
    Label(title, systemImage: "square.fill")
      .foregroundStyle(color)
  }
}

// MARK: - Allocation Insights

private struct AllocationInsightsSection: View {
  let stats: ImportedStocksStatisticsDTO?
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Portfolio Allocation")
        .font(.title3.bold())

      GlassCard(cornerRadius: 20) {
        VStack(alignment: .leading, spacing: 20) {
          Text("SECTOR WEIGHTING")
            .typography(.nano, weight: .bold)
            .tracking(1.2)
            .foregroundStyle(.secondary)

          if let sectors = stats?.sectorAllocations, !sectors.isEmpty {
            ZStack {
                Chart(sectors, id: \.sector) { item in
                  SectorMark(
                    angle: .value("Weight", item.weightPercent),
                    innerRadius: .ratio(0.6),
                    angularInset: 1
                  )
                  .foregroundStyle(color(for: item.sector, colorScheme: colorScheme))
                  .annotation(position: .overlay) {
                      if item.weightPercent > 5 {
                          Text("\(Int(item.weightPercent))%")
                              .typography(.nano, weight: .bold)
                              .foregroundStyle(.white)
                      }
                  }
                }
                .frame(minHeight: 220)

                VStack {
                    Text("Total Value")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text((stats?.totalMarketValue ?? 0).formatted(.currency(code: "USD")))
                        .font(.headline.bold())
                }
            }

            VStack(spacing: 16) {
              Text("Sector Weighting")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)

              ForEach(sectors.sorted(by: { $0.weightPercent > $1.weightPercent }), id: \.sector) { item in
                HStack(spacing: 16) {
                  RoundedRectangle(cornerRadius: 8)
                    .fill(color(for: item.sector, colorScheme: colorScheme).opacity(0.2))
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: icon(for: item.sector))
                            .foregroundStyle(color(for: item.sector, colorScheme: colorScheme))
                    }

                  Text(item.sector)
                    .font(.subheadline)

                  Spacer()

                  let value = (stats?.totalMarketValue ?? 0) * (item.weightPercent / 100.0)
                  Text("\(Int(item.weightPercent))% | \(value.formatted(.currency(code: "USD")))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
              }
            }
          } else {
            Text("No sector data available")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, minHeight: 220)
          }
        }
        .padding(20)
      }
    }
  }

  private func icon(for sector: String) -> String {
      switch sector.lowercased() {
      case "technology": return "cpu"
      case "finance", "financial Services": return "building.columns.fill"
      case "energy": return "bolt.fill"
      case "healthcare": return "heart.text.square.fill"
      case "consumer cyclical": return "cart.fill"
      case "communication services": return "network"
      default: return "circle.grid.2x2.fill"
      }
  }

  private func color(for sector: String, colorScheme: ColorScheme) -> Color {
      switch sector.lowercased() {
      case "technology": return .blue
      case "finance", "financial Services": return AppTheme.Colors.success
      case "energy": return .orange
      case "healthcare": return .purple
      case "consumer cyclical": return .pink
      case "communication services": return .teal
      default: return .gray
      }
  }
}

// MARK: - Performance Breakdown

private struct PerformanceBreakdownCard: View {
  let stats: ImportedStocksStatisticsDTO?
  @Environment(\.colorScheme) private var colorScheme

  private var winnersValue: Double {
    stats?.stockSummaries.filter { $0.unrealizedPnl > 0 }.reduce(0) { $0 + $1.unrealizedPnl } ?? 0
  }

  private var losersValue: Double {
    abs(stats?.stockSummaries.filter { $0.unrealizedPnl < 0 }.reduce(0) { $0 + $1.unrealizedPnl } ?? 0)
  }

  private var winnersCount: Int {
    stats?.stockSummaries.filter { $0.unrealizedPnl > 0 }.count ?? 0
  }

  private var losersCount: Int {
    stats?.stockSummaries.filter { $0.unrealizedPnl < 0 }.count ?? 0
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Portfolio Performance")
        .font(.title3.bold())

      GlassCard(cornerRadius: 20) {
        VStack(alignment: .leading, spacing: 20) {
          HStack {
            Text("WINNERS VS LOSERS")
              .typography(.nano, weight: .bold)
              .tracking(1.2)
              .foregroundStyle(.secondary)
            Spacer()
            Text("\(winnersCount + losersCount) Positions")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }

          if winnersValue + losersValue > 0 {
            Chart {
              SectorMark(
                angle: .value("Amount", winnersValue),
                innerRadius: .ratio(0.6),
                outerRadius: .ratio(1.0),
                angularInset: 2
              )
              .foregroundStyle(AppTheme.Colors.success.gradient)

              SectorMark(
                angle: .value("Amount", losersValue),
                innerRadius: .ratio(0.6),
                outerRadius: .ratio(1.0),
                angularInset: 2
              )
              .foregroundStyle(AppTheme.Colors.danger.gradient)
            }
            .frame(minHeight: 180)
            .overlay {
              VStack(spacing: 4) {
                Text("Net P&L")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                Text((stats?.totalUnrealizedPnl ?? 0).formatted(.currency(code: "USD")))
                  .font(.title3.bold())
                  .foregroundStyle((stats?.totalUnrealizedPnl ?? 0) >= 0 ? AppTheme.Colors.gain : AppTheme.Colors.loss)
              }
            }

            HStack(spacing: 40) {
              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                  Circle()
                    .fill(AppTheme.Colors.success)
                    .frame(width: 8, height: 8)
                  Text("Winners")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Text(winnersValue.formatted(.currency(code: "USD")))
                  .font(.headline.bold())
                  .foregroundStyle(AppTheme.Colors.success)
                Text("\(winnersCount) positions")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }

              VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                  Circle()
                    .fill(AppTheme.Colors.danger)
                    .frame(width: 8, height: 8)
                  Text("Losers")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Text(losersValue.formatted(.currency(code: "USD")))
                  .font(.headline.bold())
                  .foregroundStyle(AppTheme.Colors.danger)
                Text("\(losersCount) positions")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
          } else {
            Text("No performance data available")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .center)
              .padding(.vertical, 40)
              .frame(minHeight: 180)
          }
        }
        .padding(20)
      }
    }
  }
}

// MARK: - Cash Flow Analysis

private struct CashFlowAnalysisCard: View {
  let points: [ReportsCashFlowPointResponse]
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Cash Flow History")
        .font(.title3.bold())

      GlassCard(cornerRadius: 20) {
        VStack(alignment: .leading, spacing: 16) {
          if points.isEmpty {
            ResearchPlaceholderCard(title: "No cash flow data", bodyText: "Add salary and expense data to see monthly cash flow.")
          } else {
            Chart {
              ForEach(points) { point in
                BarMark(
                  x: .value("Month", monthLabel(for: point.monthStart)),
                  y: .value("Amount", point.income)
                )
                .foregroundStyle(AppTheme.Colors.success.opacity(0.8))
                .position(by: .value("Type", "Income"))

                BarMark(
                  x: .value("Month", monthLabel(for: point.monthStart)),
                  y: .value("Amount", point.expenses)
                )
                .foregroundStyle(AppTheme.Colors.danger.opacity(0.8))
                .position(by: .value("Type", "Expenses"))
              }
            }
            .frame(minHeight: 200)

            HStack(spacing: 20) {
              Label("Income", systemImage: "square.fill").foregroundStyle(AppTheme.Colors.success)
              Label("Expenses", systemImage: "square.fill").foregroundStyle(AppTheme.Colors.danger)
            }
            .font(.caption2.bold())
          }
        }
        .padding(20)
      }
    }
  }

  private func monthLabel(for monthStart: String) -> String {
    guard let date = BudgetDay.date(monthStart) else { return monthStart }
    return date.formatted(.dateTime.month(.abbreviated))
  }
}

// MARK: - Quick Stats Card

private struct QuickStatsCard: View {
  let summary: BudgetMonthSummary
  let stats: ImportedStocksStatisticsDTO?
  @Environment(\.colorScheme) private var colorScheme
  
  private var savingsRate: Int? { summary.standing.leftPercent }
  private var budgetUsage: Int? { summary.standing.spentPercent }

  /// A dash without a budget: 0% would be a claim.
  private func percentText(_ percent: Int?) -> String {
    percent.map { "\($0)%" } ?? "\u{2014}"
  }
  
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Quick Stats")
        .font(.title3.bold())
      
      GlassCard(cornerRadius: 20) {
        VStack(spacing: 16) {
          HStack(spacing: 16) {
            QuickStatItem(
              icon: "chart.line.uptrend.xyaxis",
              title: "Savings Rate",
              value: percentText(savingsRate),
              color: (savingsRate ?? 0) >= 20 ? AppTheme.Colors.gain : .orange
            )
            
            Divider()
            
            QuickStatItem(
              icon: "creditcard",
              title: "Budget Used",
              value: percentText(budgetUsage),
              color: (budgetUsage ?? 0) > 100 ? AppTheme.Colors.loss : .blue
            )
          }
          
          Divider().opacity(0.1)
          
          HStack(spacing: 16) {
            QuickStatItem(
              icon: "briefcase",
              title: "Portfolio",
              value: (stats?.totalMarketValue ?? 0).compactCurrency(),
              color: AppTheme.Colors.success
            )
            
            Divider()
            
            QuickStatItem(
              icon: "square.stack.3d.up",
              title: "Positions",
              value: "\(stats?.totalPositions ?? 0)",
              color: .purple
            )
          }
        }
        .padding(20)
      }
    }
  }
}

private struct QuickStatItem: View {
  let icon: String
  let title: String
  let value: String
  let color: Color
  
  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: icon)
        .font(.title2)
        .foregroundStyle(color)
      
      Text(value)
        .font(.title2.bold())
        .foregroundStyle(color)
      
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
  }
}

// MARK: - Smart Insights Card

private struct SmartInsightsCard: View {
  let summary: BudgetMonthSummary?
  let stats: ImportedStocksStatisticsDTO?
  @Environment(\.colorScheme) private var colorScheme
  
  private var insights: [Insight] {
    var result: [Insight] = []
    
    if let summary {
      let savingsRate = summary.salary > 0 ? summary.standing.left / summary.salary * 100 : 0
      
      if savingsRate >= 30 {
        result.append(Insight(
          icon: "star.fill",
          text: "Excellent! You're saving \(summary.standing.leftPercent ?? 0)% of your income",
          color: AppTheme.Colors.success
        ))
      } else if savingsRate < 10 && summary.salary > 0 {
        result.append(Insight(
          icon: "exclamationmark.triangle.fill",
          text: "Low savings rate (\(summary.standing.leftPercent ?? 0)%). Consider reducing expenses",
          color: .orange
        ))
      }
      
      if let overPlan = summary.standing.overPlan, overPlan > 0 {
        let amount = MoneyFormatter.string(overPlan, currencyCode: summary.currencyCode)
        result.append(Insight(
          icon: "exclamationmark.circle.fill",
          text: String(localized: "\(amount) over plan"),
          color: AppTheme.Colors.danger
        ))
      }
      
      let fundamentalsActual = summary.myPillarActuals[.fundamentals] ?? 0
      let fundamentalsTarget = summary.salary * 0.5
      if fundamentalsActual > fundamentalsTarget * 1.2 {
        result.append(Insight(
          icon: "house.fill",
          text: "Fundamentals spending is 20% above target",
          color: .orange
        ))
      }
    }
    
    if let stats, stats.totalPositions > 0 {
      let pnlPercent = stats.totalCostBasis > 0 ? (stats.totalUnrealizedPnl / stats.totalCostBasis) * 100 : 0
      if pnlPercent > 20 {
        result.append(Insight(
          icon: "chart.line.uptrend.xyaxis",
          text: "Portfolio up \(Int(pnlPercent))%! Consider rebalancing",
          color: AppTheme.Colors.success
        ))
      }
    }
    
    if result.isEmpty {
      result.append(Insight(
        icon: "chart.bar.doc.horizontal",
        text: "Add expense and portfolio data to unlock insights",
        color: .secondary
      ))
    }
    
    return result
  }
  
  struct Insight: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    let color: Color
  }
  
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Insights")
        .font(.title3.bold())
      
      GlassCard(cornerRadius: 20) {
        VStack(alignment: .leading, spacing: 16) {
          ForEach(insights) { insight in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: insight.icon)
                .font(.title3)
                .foregroundStyle(insight.color)
                .frame(width: 24)
              
              Text(insight.text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
              
              Spacer()
            }
            
            if insight.id != insights.last?.id {
              Divider().opacity(0.1)
            }
          }
        }
        .padding(20)
      }
    }
  }
}
