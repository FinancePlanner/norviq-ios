import SwiftUI
import Observation
import OSLog
import StockPlanShared
import Factory

private let homePerformanceLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
  category: "HomePerformance"
)

/// Today (DS 2.0 § 7.6): the guided card while it shows, then six sections in
/// order — the summary header, the value hero, your focus today, the Close,
/// this month and recent activity. A search query replaces all of them with
/// its results; clearing it brings them back from the loader without a reload.
@MainActor
struct DashboardRoot: View {
  @Binding var selectedTab: AppTab
  /// Today's stack: Settings and the notification inbox push onto it.
  @Binding var path: NavigationPath
  @Binding var isCapturePresented: Bool
  @Bindable var budgetStore: BudgetPlannerViewModel
  /// Lands a focus item or a This month row on its tab (the shell's resolver).
  let onNavigate: (NavigationRequest) -> Void
  @State private var searchViewModel = AssetSearchViewModel()
  @State private var activityViewModel = ActivityViewModel()
  @State private var marketBriefViewModel = MarketBriefViewModel()
  @State private var focusPoints = FocusPointsViewModel()
  @State private var cadence = TodayCadenceModel()
  /// Created on first load, when the guided coordinator can be read from the environment.
  @State private var loader: TodayLoader?
  @State private var isEarningsCalendarPresented = false
  @State private var hasLoadedContent = false
  @State private var profile = UserProfileViewModel()
  @Environment(GuidedStartCoordinator.self) private var guided: GuidedStartCoordinator?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @InjectedObservable(\Container.marketBriefRouter) private var marketBriefRouter
  @InjectedObservable(\Container.socialStore) private var socialStore
  @InjectedObservable(\Container.billingManager) private var billingManager

  private let dashboardService: any DashboardServicing = Container.shared.dashboardService()

  private var greetingText: String {
    TodayGreeting.text(hour: Calendar.current.component(.hour, from: Date()))
  }

  /// "See all" on Recent activity: pushes the full feed onto Today's stack.
  static func seeAllActivity(path: Binding<NavigationPath>) -> () -> Void {
    { path.wrappedValue.append(TodayRoute.activity) }
  }

  /// Today is loaded only when a load ran to the end, uncancelled, and left a
  /// state to show. A `.task` cancelled by a push (bell, avatar, a notification)
  /// therefore loads again when Today reappears, instead of a lasting skeleton.
  static func didLoad(cancelled: Bool, hasState: Bool) -> Bool {
    !cancelled && hasState
  }

  /// Results replace the sections while the query has any text.
  static func isSearching(_ query: String) -> Bool {
    !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// Budget-streak XP is sent once the social layer is known to be on.
  private var isLeaderboardOn: Bool { socialStore.config.enabled && socialStore.config.leaderboards }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollViewReader { scrollProxy in
        ScrollView {
          content
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            // Center the dashboard column on iPad rather than stretching data
            // edge-to-edge (Guideline 4). Background below still fills the screen.
            .maxContentWidth(regularSizeClass: ContentWidth.dense)
        }
        // A brief push or link: bring the card into view. A search in progress
        // gives way first, since results replace the card.
        .onChange(of: marketBriefRouter.openCount) {
          let wasSearching = Self.isSearching(searchViewModel.query)
          if wasSearching { searchViewModel.query = "" }
          Task {
            if wasSearching { await Task.yield() }
            withAnimation(reduceMotion ? AppMotion.reduced : AppMotion.structural) {
              scrollProxy.scrollTo(MarketBriefCard.scrollID, anchor: .top)
            }
          }
        }
      }
      .vigilScreenBackground()
      .navigationTitle(greetingText)
      .collapsedDisplayTitle(greetingText)
      .navigationBarTitleDisplayMode(.large)
      .qScope(.home)
      // Friends and Groups live in More, so Today has no invite or section to hand on.
      .navigationDestination(for: AppDestination.self) {
        destinationView($0, path: $path, pendingInviteCode: .constant(nil), pendingSocialSection: .constant(nil))
      }
      // Screens only Today opens; they read Today's own models.
      .navigationDestination(for: TodayRoute.self) { route in
        switch route {
        case .activity:
          TodayActivityScreen(
            activityViewModel: activityViewModel,
            budgetStore: budgetStore,
            portfolioCurrencyCode: loader?.state?.hero.seriesCurrencyCode
          )
        }
      }
      .task {
        await handleInitialTask()
      }
      // Forced, so a name changed in Settings shows on the way back.
      .task { await profile.load(force: true) }
      .task(id: isLeaderboardOn) {
        guard isLeaderboardOn else { return }
        await Container.shared.gamificationStore().reportBudgetStreakIfNeeded()
      }
      .onReceive(NotificationCenter.default.publisher(for: .portfolioDataDidChange)) { _ in
        handleHomeDataDidChange()
      }
      .onChange(of: selectedTab) { _, tab in
        handleTabSelectionChange(tab)
      }
      .onReceive(NotificationCenter.default.publisher(for: .budgetPlannerDataDidChange)) { _ in
        handleHomeDataDidChange()
      }
      .toolbar {
        // The greeting in the display face (DS 2.0 § 9.0 Q2), in the large-title
        // slot so it stays system chrome. navigationTitle above still supplies the
        // collapsed inline title, the back-button label and iOS 18's large title.
        if #available(iOS 26.0, *) {
          ToolbarItem(placement: .largeTitle) {
            Text(greetingText)
              .typography(.displayTitle)
              // 28pt serif at AX3 outgrows the slot: two lines, then a little
              // shrink, never an ellipsis.
              .lineLimit(2)
              .minimumScaleFactor(0.8)
              .foregroundStyle(AppTheme.Colors.foreground)
              .accessibilityAddTraits(.isHeader)
          }
        }
        ToolbarItem(placement: .primaryAction) {
          Button("Capture expense", systemImage: "plus") {
            isCapturePresented = true
          }
          .labelStyle(.iconOnly)
          .accessibilityLabel(LocalizedStringKey("Capture expense"))
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Notifications", systemImage: "bell") {
            path.append(AppDestination.notifications)
          }
          .labelStyle(.iconOnly)
          .accessibilityIdentifier("today.notifications")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            path.append(AppDestination.settings)
          } label: {
            AccountAvatar(
              initial: MoreHubModel.account(username: profile.profile?.username, email: profile.profile?.email).initial,
              size: 28
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
          }
          .accessibilityLabel(Text("Account"))
          .accessibilityHint(Text("Opens Settings"))
          .accessibilityIdentifier("today.account")
        }
      }
      .searchable(
        text: $searchViewModel.query,
        placement: .navigationBarDrawer(displayMode: .always),
        prompt: LocalizedStringKey("Search stocks, ETFs, or owned assets")
      )
      .onChange(of: searchViewModel.query) { _, _ in
        handleSearchQueryChange()
      }
      .onSubmit(of: .search) {
        handleSearchSubmit()
      }
      // The earnings focus item opens the calendar itself (it owns its stack and Done).
      .sheet(isPresented: $isEarningsCalendarPresented) {
        EarningsCalendarScreen()
      }
    }
  }

  // MARK: - Sections

  private var content: some View {
    VStack(spacing: 20) {
      if Self.isSearching(searchViewModel.query) {
        AssetSearchCard(viewModel: searchViewModel)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("today.search")
          .transition(.opacity.combined(with: .move(edge: .top)))
      } else {
        if let guided, guided.isCardVisible {
          GuidedStartCard(
            progress: guided.progress,
            message: guided.inlineMessage,
            onSelect: { step in Task { await guided.start(step) } },
            onDismiss: { Task { await guided.dismissCard() } }
          )
          .onAppear { guided.noteCardShown() }
        }

        TodayHeaderSection(state: loader?.state)

        if let loader {
          TodayHeroSection(loader: loader)
        }

        if let state = loader?.state {
          TodayFocusSection(
            // The setup item follows the coordinator live, not the load's snapshot.
            input: state.focusInput.replacingSetup(TodayLoader.setup(from: guided)),
            today: TodayLoader.dayString(Date(), calendar: .current),
            budgetCurrency: budgetStore.currentMonthCurrencyCode,
            onOpen: open
          )
        }

        FocusWeekSection(viewModel: focusPoints)

        if let signal = cadence.signal {
          TodayCadenceCard(signal: signal) { onNavigate(.cadence) }
        }

        // Outside every condition but search: a brief push must land on a card.
        MarketBriefCard(viewModel: marketBriefViewModel)

        HubRowsCard(rows: TodayHubModel.rows, userIsPro: billingManager.isPro) { row in
          if case let .push(destination) = row.action { path.append(destination) }
        }

        if let state = loader?.state {
          TodayThisMonthSection(
            month: state.thisMonth,
            onOpenBudget: { onNavigate(.budget) },
            onOpenGoals: { onNavigate(.goals) },
            onRetry: retry
          )
        }

        UnifiedActivityFeed(limit: 5,
          viewModel: activityViewModel,
          portfolioCurrencyCode: loader?.state?.hero.seriesCurrencyCode,
          spendingCurrencyCode: budgetStore.currentMonthCurrencyCode,
          // The full feed, with recent spend and the Financial Health score.
          onSeeAll: Self.seeAllActivity(path: $path)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.activity")
      }
    }
    .appAnimation(AppMotion.structural, value: Self.isSearching(searchViewModel.query))
    // Above the search branch, so a query never resets the brief.
    .marketBriefLifecycle(marketBriefViewModel)
    .todayCadenceLifecycle(cadence, isTodaySelected: selectedTab == .today)
    // Values that load on their own reach the page without another fetch.
    .onChange(of: TodayLoader.setup(from: guided)) { loader?.refreshContext() }
    .onChange(of: marketBriefViewModel.latest) { loader?.refreshContext() }
    .onChange(of: budgetStore.currentMonthCurrencyCode) { loader?.refreshContext() }
    .onChange(of: guided.map(ObjectIdentifier.init)) {
      loader?.guided = guided
      loader?.refreshContext()
    }
  }

  /// A focus item: its tab, its guided step, or the earnings calendar.
  private func open(_ item: FocusItem) {
    switch TodayLinks.link(for: item, alertPortfolio: { loader?.portfolioID(forAlert: $0) }) {
    case let .navigate(request): onNavigate(request)
    case let .startGuided(step): Task { await guided?.start(step) }
    case .earningsCalendar: isEarningsCalendarPresented = true
    case nil: break
    }
  }

  private func retry() {
    Task { await loader?.load() }
  }

  // MARK: - Loading

  private func handleInitialTask() async {
    await loadContent()
  }

  private func handleHomeDataDidChange() {
    Task {
      await loader?.load()
      await activityViewModel.loadActivities()
    }
  }

  private func handleTabSelectionChange(_ tab: AppTab) {
    guard tab == .today else { return }
    Task { await loadContent(force: true) }
  }

  private func handleSearchQueryChange() {
    searchViewModel.queryChanged()
  }

  private func handleSearchSubmit() {
    Task { await searchViewModel.searchNow() }
  }

  private func ensureLoader() -> TodayLoader {
    if let loader { return loader }
    let created = TodayLoader(guided: guided, budgetStore: budgetStore, brief: marketBriefViewModel)
    loader = created
    return created
  }

  private func loadContent(force: Bool = false) async {
    guard force || !hasLoadedContent else { return }
    let loader = ensureLoader()
    async let todayLoad: Void = loader.load()
    async let insightsLoad: Void = loadInsights()
    async let activityLoad: Void = activityViewModel.loadActivities()
    async let budgetLoad: Void = budgetStore.load(force: force)
    async let focusLoad: Void = focusPoints.load()
    _ = await (todayLoad, insightsLoad, activityLoad, budgetLoad, focusLoad)
    // The budget's currency may have arrived after the load read it.
    loader.refreshContext()
    if Self.didLoad(cancelled: Task.isCancelled, hasState: loader.state != nil) {
      hasLoadedContent = true
    }
  }

  /// Nothing on Today shows the insights any more; the budget streak in them
  /// still drives the review prompt and the streak XP.
  private func loadInsights() async {
    do {
      let insights = try await dashboardService.getInsights()
      await considerBudgetStreakReview(insights.budgetStreak)
      await reportBudgetStreak(insights.budgetStreak)
    } catch {
      homePerformanceLogger.error("Dashboard insights load failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Closing out a compliant budget month is the clearest "this app worked for me"
  /// moment the product has.
  ///
  /// Only milestone lengths qualify, not every month — the trigger is keyed by month
  /// count, so without this filter a long streak would offer a fresh candidate every
  /// single month and lean entirely on the cooldown to stay quiet.
  private func considerBudgetStreakReview(_ streakMonths: Int) async {
      guard ReviewPromptCoordinator.Policy.budgetStreakMilestones.contains(streakMonths) else {
          return
      }
      let userID = await Container.shared.authSessionStore().currentUserID
      guard !userID.isEmpty else { return }
      Container.shared.reviewPromptCoordinator()
          .consider(.budgetStreakReached(months: streakMonths), userID: userID)
  }

  /// The server awards budget-streak XP from this fact. The store sends it at
  /// most once per session, and only once the social layer is known to be on;
  /// the `isLeaderboardOn` task flushes it if the config arrives later.
  private func reportBudgetStreak(_ streakMonths: Int) async {
      let gamification = Container.shared.gamificationStore()
      gamification.noteBudgetStreak(months: streakMonths)
      let config = Container.shared.socialStore().config
      guard config.enabled, config.leaderboards else { return }
      await gamification.reportBudgetStreakIfNeeded()
  }
}

private struct AssetSearchCard: View {
  var viewModel: AssetSearchViewModel
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 12) {
        Text("Search results")
          .typography(.small, weight: .semibold)

        if viewModel.isLoading {
          ProgressView("Searching...")
            .frame(maxWidth: .infinity)
        } else if let errorMessage = viewModel.errorMessage {
          Text(errorMessage)
            .typography(.small)
            .foregroundStyle(AppTheme.Colors.danger)
        } else if viewModel.results.isEmpty {
          Text("No assets found for this query.")
            .typography(.small)
            .foregroundStyle(.secondary)
        } else {
          ForEach(viewModel.results) { result in
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text(result.symbol)
                  .typography(.label, weight: .semibold)
                Spacer()
                if let exchange = result.exchange {
                  Text(exchange)
                    .typography(.caption)
                    .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
                }
              }

              Text(result.name)
                .typography(.small)
                .foregroundStyle(.secondary)

              if result.hasPeriodReturns {
                HStack(spacing: 12) {
                  searchReturnLabel("3M", result.threeMonth)
                  searchReturnLabel("6M", result.sixMonth)
                  searchReturnLabel("YTD", result.yearToDate)
                }
              }
            }

            if result.id != viewModel.results.last?.id {
              Divider()
            }
          }
        }
      }
      // The page is as wide as this card, and so is its background.
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func searchReturnLabel(_ title: String, _ value: Double?) -> some View {
    HStack(spacing: 4) {
      Text(title)
        .typography(.caption)
        .foregroundStyle(.secondary)
      Text(PeriodReturnFormatting.percentText(value))
        .typography(.small, weight: .semibold)
        .foregroundStyle(searchReturnColor(value))
        .monospacedDigit()
    }
    .accessibilityLabel(PeriodReturnFormatting.accessibilityLabel(period: title, value: value))
  }

  private func searchReturnColor(_ value: Double?) -> Color {
    guard let value else { return .secondary }
    return value < 0 ? AppTheme.Colors.danger : AppTheme.Colors.success
  }
}
