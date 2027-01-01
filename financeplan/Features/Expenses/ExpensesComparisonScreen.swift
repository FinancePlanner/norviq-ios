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
      SpendingInsightsSection(
        monthSummary: reportsViewModel.latestMonthSummary,
        pillarSummaries: reportsViewModel.latestPillarSummaries,
        partnerName: reportsViewModel.partnerDisplayName,
        hasPartner: reportsViewModel.hasPartner
      )
    case .budget:
      BudgetTrackingCard(
        summary: reportsViewModel.latestMonthSummary,
        partnerName: reportsViewModel.partnerDisplayName,
        hasPartner: reportsViewModel.hasPartner
      )
    case .savings:
      SavingsRateCard(summary: reportsViewModel.latestMonthSummary)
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

  private func initialLoad() async {
    await reloadReports(force: true)
  }

  private func reloadReports(force: Bool = false) async {
    await reportsViewModel.load(force: force)
  }

  private func retryLoad() {
    Task { await reloadReports(force: true) }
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
  let onRetry: () -> Void
  let cardContent: (ReportCard) -> CardContent

  var body: some View {
    // Lazy: report cards are heavy (charts) and ReportCardsSection is a bare
    // ForEach, so it flattens into this stack and cards build as they scroll in.
    LazyVStack(spacing: 24) {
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
        ReportCardsSection(cards: cards, content: cardContent)
      }
    }
  }
}

// MARK: - Customize Dashboard Sheet

private struct IdentifiedImage: Identifiable {
  let id = UUID()
  let uiImage: UIImage
}

private struct ShareableChartButton<Content: View>: View {
  @Environment(\.displayScale) private var displayScale
  let title: String
  @ViewBuilder let content: Content
  @State private var exportedImage: IdentifiedImage?

  var body: some View {
    Button("Share chart", systemImage: "square.and.arrow.up") {
      exportChart()
    }
    .labelStyle(.iconOnly)
    .font(.subheadline)
    .sheet(item: $exportedImage) { identified in
      ShareSheet(items: [identified.uiImage])
    }
  }

  @MainActor
  private func exportChart() {
    let exportView = VStack(spacing: 16) {
      Text(title)
        .font(.title2.bold())
        .frame(maxWidth: .infinity, alignment: .leading)
      content
    }
    .padding(24)
    .background(Color(uiColor: .systemBackground))

    if let image = ChartExporter.exportToImage(exportView, size: CGSize(width: 800, height: 600), scale: displayScale) {
      exportedImage = IdentifiedImage(uiImage: image)
    }
  }
}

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
              
              Text(card.rawValue)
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

// MARK: - Spending Insights

private struct SpendingInsightsSection: View {
  let monthSummary: BudgetMonthSummary?
  let pillarSummaries: [PillarPlanningSummaryResponse]
  let partnerName: String
  let hasPartner: Bool
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var selectedPillar: PillarSelection?

  /// BudgetPillar is Hashable but not Identifiable, so it is wrapped rather than
  /// presented through a bool alongside a separate optional.
  private struct PillarSelection: Identifiable {
    let pillar: BudgetPillar
    var id: BudgetPillar { pillar }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Household Spending")
          .font(.title3.bold())
        Spacer()
        if let latest = monthSummary, !pillarSummaries.isEmpty {
          ShareableChartButton(title: "Household Spending - \(latest.longLabel)") {
            spendingChartContent(latest: latest)
          }
        }
      }

      if let latest = monthSummary, !pillarSummaries.isEmpty {
        GlassCard(cornerRadius: 20) {
          VStack(alignment: .leading, spacing: 16) {
            spendingChartContent(latest: latest)
          }
          .padding(20)
        }
        .sheet(item: $selectedPillar) { selection in
          if let summary = pillarSummaries.first(where: { $0.pillar == selection.pillar }) {
            let pillar = selection.pillar
            PillarDetailSheet(
              pillar: pillar,
              summary: summary,
              monthSummary: latest,
              partnerName: partnerName,
              hasPartner: hasPartner
            )
          }
        }
      } else {
        ResearchPlaceholderCard(title: "No spending data", bodyText: "Start logging your expenses to see detailed reports.")
      }
    }
  }
  
  @ViewBuilder
  private func spendingChartContent(latest: BudgetMonthSummary) -> some View {
    HStack {
      Text("LATEST MONTH BREAKDOWN")
        .typography(.nano, weight: .bold)
        .tracking(1.2)
        .foregroundStyle(.secondary)
      Spacer()
      Text(latest.longLabel)
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    Chart {
      ForEach(pillarSummaries.sorted(by: { $0.actualAmount > $1.actualAmount }), id: \.pillar) { summary in
        SectorMark(
          angle: .value("Amount", summary.actualAmount),
          angularInset: 1
        )
        .foregroundStyle(summary.pillar.color(for: colorScheme))
        .annotation(position: .overlay) {
            if let share = BudgetStanding.shareText(summary.actualAmount, of: latest.actual),
               summary.actualAmount / latest.actual > 0.05 {
                VStack {
                    Text(summary.pillar.title)
                        .typography(.nano, weight: .bold)
                    Text(verbatim: share)
                        .typography(.nano)
                }
                .foregroundStyle(.primary)
                .padding(4)
                .background(AppTheme.Colors.tertiaryFill, in: .rect(cornerRadius: 4))
            }
        }
      }
    }
    .frame(minHeight: 220)
    .accessibilityIdentifier("reports.spendingChart")

    VStack(spacing: 16) {
      BudgetAmountColumns(items: people(latest))

      Text("Top Spending Categories")
        .font(.headline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)

      ForEach(pillarSummaries.sorted(by: { $0.actualAmount > $1.actualAmount }), id: \.pillar) { summary in
        Button {
          selectedPillar = PillarSelection(pillar: summary.pillar)
        } label: {
          HStack(spacing: 16) {
            Circle()
              .fill(summary.pillar.color(for: colorScheme).opacity(0.2))
              .frame(width: 40, height: 40)
              .overlay {
                  Image(systemName: icon(for: summary.pillar))
                      .foregroundStyle(summary.pillar.color(for: colorScheme))
              }

            VStack(alignment: .leading, spacing: 4) {
              HStack {
                  Text(summary.pillar.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                  Spacer()
                  Text(verbatim: BudgetReportText.planUse(actual: summary.actualAmount, planned: summary.plannedAmount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
              }

              HStack {
                  Text(verbatim: MoneyFormatter.string(summary.actualAmount, currencyCode: latest.currencyCode))
                    .font(.subheadline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .layoutPriority(1)
                    .foregroundStyle(.secondary)

                  Spacer()

                  if summary.plannedAmount > 0, !dynamicTypeSize.isAccessibilitySize {
                    ProgressBar(
                        value: summary.actualAmount,
                        total: summary.plannedAmount,
                        color: summary.pillar.color(for: colorScheme),
                        height: 6,
                        showPattern: false
                    )
                    .frame(width: 100)
                  }
              }
            }
            
            Image(systemName: "chevron.right")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
.buttonStyle(.bordered)
      }
    }
  }

  private func icon(for pillar: BudgetPillar) -> String {
      if pillar == .fundamentals { return "house.fill" }
      if pillar == .futureYou { return "leaf.fill" }
      if pillar == .fun { return "popcorn.fill" }
      return "square.stack.3d.up.fill"
  }

  private func people(_ latest: BudgetMonthSummary) -> [BudgetAmountColumns.Item] {
    func item(_ title: String, _ value: Double) -> BudgetAmountColumns.Item {
      .init(title: title, amount: MoneyFormatter.string(value, currencyCode: latest.currencyCode))
    }
    let total = item(String(localized: "Total"), latest.actual)
    guard hasPartner else { return [total] }
    return [total, item(String(localized: "Me"), latest.myActual), item(partnerName, latest.partnerActual)]
  }
}

/// Texts the budget cards in Reports share.
nonisolated enum BudgetReportText {
  /// "45% of plan", or that nothing was planned: never "0%" of nothing.
  static func planUse(actual: Double, planned: Double) -> String {
    guard let percent = BudgetStanding.percent(actual, of: planned) else { return String(localized: "Not in plan") }
    return String(localized: "\(percent)% of plan")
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

// MARK: - Budget Tracking

private struct BudgetTrackingCard: View {
  let summary: BudgetMonthSummary?
  let partnerName: String
  let hasPartner: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Budget Tracking")
        .font(.title3.bold())

      if let latest = summary {
        let standing = latest.standing
        GlassCard(cornerRadius: 20) {
          VStack(alignment: .leading, spacing: 20) {
            HStack {
              Text(standing.hasPlan ? "PLANNED VS ACTUAL" : "BUDGET")
                .typography(.nano, weight: .bold)
                .tracking(1.2)
                .foregroundStyle(.secondary)
              Spacer()
              Text(latest.longLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if standing.hasPlan {
              planChart(standing, latest: latest)
              BudgetAmountColumns(items: planItems(standing, latest: latest))
            } else {
              budgetUse(standing, latest: latest)
            }

            if hasPartner {
              Divider().opacity(0.1)
              personRow(title: String(localized: "Me"), planned: latest.myPlanned, actual: latest.myActual, latest: latest)
              personRow(title: partnerName, planned: latest.partnerPlanned, actual: latest.partnerActual, latest: latest)
            }
          }
          .padding(20)
        }
      } else {
        ResearchPlaceholderCard(title: "No budget data", bodyText: "Create a budget snapshot to track your spending.")
      }
    }
  }

  private func money(_ value: Double, _ latest: BudgetMonthSummary) -> String {
    MoneyFormatter.string(value, currencyCode: latest.currencyCode)
  }

  private func isOverPlan(_ standing: BudgetStanding) -> Bool {
    (standing.overPlan ?? 0) > 0
  }

  private func planChart(_ standing: BudgetStanding, latest: BudgetMonthSummary) -> some View {
    Chart {
      SectorMark(
        angle: .value("Amount", standing.spent),
        innerRadius: .ratio(0.72),
        outerRadius: .ratio(1.0),
        angularInset: 2
      )
      .foregroundStyle(isOverPlan(standing) ? AppTheme.Colors.loss : AppTheme.Colors.tint)

      if standing.planned > standing.spent {
        SectorMark(
          angle: .value("Amount", standing.planned - standing.spent),
          innerRadius: .ratio(0.72),
          outerRadius: .ratio(1.0),
          angularInset: 2
        )
        .foregroundStyle(AppTheme.Colors.tertiaryFill)
      }
    }
    .frame(minHeight: 180)
    .overlay {
      VStack(spacing: 4) {
        Text("Spent")
          .font(.caption2)
          .foregroundStyle(.secondary)
        Text(verbatim: money(standing.spent, latest))
          .font(.title3.bold())
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .frame(maxWidth: 116)
        Text(verbatim: BudgetReportText.planUse(actual: standing.spent, planned: standing.planned))
          .font(.caption2)
          .foregroundStyle(isOverPlan(standing) ? AppTheme.Colors.loss : AppTheme.Colors.secondaryText)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .frame(maxWidth: 100)
      }
    }
  }

  private func planItems(_ standing: BudgetStanding, latest: BudgetMonthSummary) -> [BudgetAmountColumns.Item] {
    let last: BudgetAmountColumns.Item = if let over = standing.overPlan, over > 0 {
      .init(title: String(localized: "Over plan"), amount: money(over, latest), color: AppTheme.Colors.loss)
    } else {
      .init(title: String(localized: "Left in plan"), amount: money(standing.planned - standing.spent, latest))
    }
    return [
      .init(title: String(localized: "Planned"), amount: money(standing.planned, latest)),
      .init(title: String(localized: "Spent"), amount: money(standing.spent, latest)),
      last
    ]
  }

  /// Nothing planned: spending is compared with the budget, not with zero.
  @ViewBuilder
  private func budgetUse(_ standing: BudgetStanding, latest: BudgetMonthSummary) -> some View {
    if standing.state == .noBudget {
      BudgetAmountColumns(items: [.init(title: String(localized: "Spent"), amount: money(standing.spent, latest))])
      Text("No budget set for this month.")
        .font(.caption)
        .foregroundStyle(.secondary)
    } else {
      let isOver = standing.state == .overBudget
      ProgressBar(
        value: standing.spent,
        total: standing.budget,
        color: isOver ? AppTheme.Colors.loss : AppTheme.Colors.tint,
        height: 8,
        showPattern: false
      )
      BudgetAmountColumns(items: [
        .init(title: String(localized: "Budget"), amount: money(standing.budget, latest)),
        .init(title: String(localized: "Spent"), amount: money(standing.spent, latest)),
        .init(
          title: isOver ? String(localized: "Over budget") : String(localized: "Left"),
          amount: money(abs(standing.left), latest),
          color: isOver ? AppTheme.Colors.loss : AppTheme.Colors.foreground
        )
      ])
      Text("No planned items to compare with yet.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private func personRow(title: String, planned: Double, actual: Double, latest: BudgetMonthSummary) -> some View {
    BudgetAmountColumns(items: [
      .init(title: String(localized: "\(title), planned"), amount: money(planned, latest)),
      .init(title: String(localized: "\(title), spent"), amount: money(actual, latest))
    ])
  }
}

// MARK: - Savings Rate

private struct SavingsRateCard: View {
  let summary: BudgetMonthSummary?
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Savings Rate")
        .font(.title3.bold())

      if let latest = summary, let savingsRate = latest.standing.leftPercent, let spendingRate = latest.standing.spentPercent {
        let savingsAmount = latest.standing.left
        let savingsColor = savingsAmount < 0 ? AppTheme.Colors.loss : AppTheme.Colors.success

        GlassCard(cornerRadius: 20) {
          VStack(alignment: .leading, spacing: 20) {
            HStack {
              Text("INCOME ALLOCATION")
                .typography(.nano, weight: .bold)
                .tracking(1.2)
                .foregroundStyle(.secondary)
              Spacer()
              Text(latest.longLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Chart {
              SectorMark(
                angle: .value("Amount", savingsAmount > 0 ? savingsAmount : 0),
                innerRadius: .ratio(0.6),
                outerRadius: .ratio(1.0),
                angularInset: 2
              )
              .foregroundStyle(AppTheme.Colors.success.gradient)

              SectorMark(
                angle: .value("Amount", latest.standing.spent),
                innerRadius: .ratio(0.6),
                outerRadius: .ratio(1.0),
                angularInset: 2
              )
              .foregroundStyle(AppTheme.Colors.secondaryTint(for: colorScheme).gradient)
            }
            .frame(minHeight: 180)
            .overlay {
              VStack(spacing: 4) {
                Text("Savings Rate")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                Text(verbatim: "\(savingsRate)%")
                  .font(.largeTitle.bold())
                  .monospacedDigit()
                  .foregroundStyle(savingsColor)
              }
            }

            VStack(spacing: 12) {
              HStack {
                HStack(spacing: 8) {
                  Circle()
                    .fill(AppTheme.Colors.success)
                    .frame(width: 8, height: 8)
                  Text("Saved")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                  amount(savingsAmount, latest)
                    .foregroundStyle(savingsColor)
                  Text("\(savingsRate)% of income")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
              }

              HStack {
                HStack(spacing: 8) {
                  Circle()
                    .fill(AppTheme.Colors.secondaryTint(for: colorScheme))
                    .frame(width: 8, height: 8)
                  Text("Spent")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                  amount(latest.standing.spent, latest)
                  Text("\(spendingRate)% of income")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
              }

              Divider().opacity(0.1)

              HStack {
                Text("Total Income")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                Spacer()
                amount(latest.salary, latest)
              }
            }
          }
          .padding(20)
        }
      } else {
        ResearchPlaceholderCard(title: "No income data", bodyText: "Add your salary to budget snapshots to track savings rate.")
      }
    }
  }

  private func amount(_ value: Double, _ latest: BudgetMonthSummary) -> some View {
    Text(verbatim: MoneyFormatter.string(value, currencyCode: latest.currencyCode))
      .font(.headline.bold())
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.6)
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

  private static let monthStartParser: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 0)
    return f
  }()

  private func monthLabel(for monthStart: String) -> String {
    guard let date = Self.monthStartParser.date(from: monthStart) else { return monthStart }
    return date.formatted(.dateTime.month(.abbreviated))
  }
}

// MARK: - Pillar Detail Sheet

private struct PillarDetailSheet: View {
  let pillar: BudgetPillar
  let summary: PillarPlanningSummaryResponse
  let monthSummary: BudgetMonthSummary
  let partnerName: String
  let hasPartner: Bool
  
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  
  /// Nil when nothing was planned for this pillar.
  private var percentage: Int? {
    BudgetStanding.percent(summary.actualAmount, of: summary.plannedAmount)
  }

  private var isOverPlan: Bool {
    summary.plannedAmount > 0 && summary.actualAmount > summary.plannedAmount
  }

  private func money(_ value: Double) -> String {
    MoneyFormatter.string(value, currencyCode: monthSummary.currencyCode)
  }
  
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 24) {
          VStack(spacing: 16) {
            Circle()
              .fill(pillar.color(for: colorScheme).opacity(0.2))
              .frame(width: 80, height: 80)
              .overlay {
                Image(systemName: pillar.symbol)
                  .font(.system(size: 36))
                  .foregroundStyle(pillar.color(for: colorScheme))
              }
            
            Text(pillar.title)
              .font(.title.bold())
            
            Text(pillar.subtitle)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 32)
          }
          .padding(.top, 20)
          
          GlassCard(cornerRadius: 20) {
            VStack(spacing: 16) {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text("ACTUAL SPENDING")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                  Text(verbatim: money(summary.actualAmount))
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                  Text("PLANNED")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                  Text(verbatim: money(summary.plannedAmount))
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                }
              }
              
              if let percentage {
                Divider().opacity(0.1)

                VStack(alignment: .leading, spacing: 8) {
                  HStack {
                    Text("Plan used")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: "\(percentage)%")
                      .font(.caption.weight(.semibold))
                      .foregroundStyle(isOverPlan ? AppTheme.Colors.loss : AppTheme.Colors.foreground)
                  }

                  ProgressBar(
                    value: summary.actualAmount,
                    total: summary.plannedAmount,
                    color: isOverPlan ? AppTheme.Colors.loss : pillar.color(for: colorScheme),
                    height: 8
                  )
                }
              }
            }
            .padding(20)
          }
          
          if hasPartner {
            GlassCard(cornerRadius: AppTheme.Radius.hero) {
              VStack(alignment: .leading, spacing: 16) {
                Text("BREAKDOWN")
                  .font(.caption.weight(.bold))
                  .foregroundStyle(.secondary)

                HStack {
                  VStack(alignment: .leading, spacing: 8) {
                    Text("My spending")
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Text(verbatim: money(monthSummary.myPillarActuals[pillar] ?? 0))
                      .font(.headline.bold())
                  }
                  Spacer()
                  VStack(alignment: .trailing, spacing: 8) {
                    Text("\(partnerName)'s spending")
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Text(verbatim: money(monthSummary.partnerPillarActuals[pillar] ?? 0))
                      .font(.headline.bold())
                  }
                }

                Divider().opacity(0.1)

                HStack {
                  VStack(alignment: .leading, spacing: 8) {
                    Text("My plan")
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Text(verbatim: money(monthSummary.myPillarPlans[pillar] ?? 0))
                      .font(.headline)
                  }
                  Spacer()
                  VStack(alignment: .trailing, spacing: 8) {
                    Text("\(partnerName)'s plan")
                      .font(.subheadline)
                      .foregroundStyle(.secondary)
                    Text(verbatim: money(monthSummary.partnerPillarPlans[pillar] ?? 0))
                      .font(.headline)
                  }
                }
              }
              .padding(20)
            }
          }

          if isOverPlan {
            GlassCard(cornerRadius: AppTheme.Radius.hero) {
              HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundStyle(AppTheme.Colors.danger)
                  .font(.title3)
                
                VStack(alignment: .leading, spacing: 4) {
                  Text("Over plan")
                    .font(.headline)
                  Text("\(money(summary.actualAmount - summary.plannedAmount)) over the plan for \(pillar.title).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
              }
              .padding(20)
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 32)
      }
      .background(AppTheme.Colors.pageBackground(for: colorScheme).ignoresSafeArea())
      .navigationTitle(monthSummary.longLabel)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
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
