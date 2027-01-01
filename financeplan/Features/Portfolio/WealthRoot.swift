import SwiftUI
import Factory
import StockPlanShared

/// Toolbar destinations reached from the Portfolio segment. Value-based links
/// keep the destination screens (ScenarioPlanningScreen is ~850 lines) from
/// being constructed on every WealthRoot body pass, and put every screen on
/// the tab's path, so a push or link can clear what is open.
enum PortfolioRootRoute: Hashable {
  case workspace
  case onePage
  case grow
  case retire
  case simulator
  case scenarioPlanning
  case netWorthForecast
  case smartScreens
  case rebalancingRules
  case notifications
  case terminalPositions
  case crypto
}

/// The Wealth tab: Portfolio, Cadence and Markets behind one switch. Only the
/// segment on screen is mounted, so Q's subject and the quote refresh never
/// come from a hidden one; what each has loaded lives here and outlasts it.
@MainActor
struct WealthRoot: View {
  @Bindable var navigation: WealthNavigation
  @Binding var pendingOpenSymbol: String?
  @Binding var pendingThesisWatchOpen: Bool
  @InjectedObservable(\Container.billingManager) private var billingManager
  @InjectedObservable(\Container.cadenceStore) private var cadenceStore
  @State private var portfolioViewModel = PortfolioViewModel()
  @State private var portfolioOptions = PortfolioScreen.ListOptions()
  @State private var cadenceScope: CadenceListScope = .holdings
  @State private var marketsViewModel = MarketsViewModel()
  @State private var newsViewModel = MacroViewModel()
  @State private var moodViewModel = MarketMoodViewModel()

  private var segment: WealthSegment {
    navigation.segment.resolved(showsCadence: cadenceStore.showsSegment)
  }

  var body: some View {
    NavigationStack(path: $navigation.path) {
      segmentContent
      .safeAreaInset(edge: .top, spacing: 0) {
        WealthSegmentPicker(
          segments: WealthSegment.visible(showsCadence: cadenceStore.showsSegment),
          selection: Binding(get: { segment }, set: { navigation.segment = $0 })
        )
      }
      .navigationTitle(Text(AppTab.wealth.title))
      .vigilInlineNavigationBar()
      .toolbar(removing: .title)
      .toolbar { WealthTitleItem() }
      .navigationDestination(for: PortfolioRootRoute.self) { route in
        switch route {
        case .workspace:
          PortfolioWorkspaceScreen()
        case .onePage:
          PortfolioOnePageScreen(viewModel: portfolioViewModel)
        // Planning is ungated for the same reason the simulator is: it works
        // with no holdings, and "am I on track" is the question people arrive
        // with.
        case .grow:
          GrowScreen()
        case .retire:
          RetireScreen()
        // Deliberately not behind ProGateView: the simulator is the one
        // surface someone with no holdings can use.
        case .simulator:
          PortfolioSimulatorScreen()
        case .scenarioPlanning:
          ProGateView(billingManager: billingManager) { ScenarioPlanningScreen() }
        case .netWorthForecast:
          ProGateView(billingManager: billingManager) { NetWorthForecastScreen() }
        case .smartScreens:
          ProGateView(billingManager: billingManager) { SmartScreeningScreen() }
        case .rebalancingRules:
          ProGateView(billingManager: billingManager) { RebalancingRulesScreen() }
        case .notifications:
          NotificationInboxScreen()
        // Free, like Grow and Retire: only the AI suggestions inside are Pro.
        case .terminalPositions:
          TerminalPositionsScreen()
        // Gated inside: a free user gets its own Pro gate.
        case .crypto:
          CryptoHomeView()
        }
      }
      .navigationDestination(for: PortfolioStockRoute.self) { route in
        StockDetailScreen(stockId: route.stockID, initialSymbol: route.symbol)
          // A push can swap one stock for another in place.
          .id(route)
      }
      // Friends and Groups live in More, so Wealth has no invite or section to hand on.
      .navigationDestination(for: AppDestination.self) {
        destinationView(
          $0, path: $navigation.path, pendingInviteCode: .constant(nil), pendingSocialSection: .constant(nil))
      }
      .pilotDestinations()
      .toolsDestinations()
      .navigationDestination(for: AutomationNavigationDestination.self) { destination in
        if destination.requiresPro {
          ProGateView(billingManager: billingManager) { AutomationDestinationView(destination: destination) }
        } else {
          AutomationDestinationView(destination: destination)
        }
      }
      // The Cadence segment and the DCA card link wait for this probe.
      .task {
        if cadenceStore.needsProbe {
          await cadenceStore.load()
        }
      }
    }
    .environment(portfolioViewModel)
    .environment(navigation)
  }

  @ViewBuilder private var segmentContent: some View {
    switch segment {
    case .portfolio:
      PortfolioScreen(
        pendingOpenSymbol: $pendingOpenSymbol,
        pendingThesisWatchOpen: $pendingThesisWatchOpen,
        options: $portfolioOptions
      )
      .qScope(.portfolio)
      .vigilScreenBackground()
      .toolbar { portfolioToolbar }
    case .cadence:
      CadenceZonesScreen(scope: $cadenceScope, moodViewModel: moodViewModel)
    case .markets:
      MarketsScreen(viewModel: marketsViewModel, newsViewModel: newsViewModel, moodViewModel: moodViewModel)
    }
  }

  /// One menu beside the title: more buttons than this and iOS moves the +
  /// into an overflow menu, the more so in Portuguese.
  @ToolbarContentBuilder private var portfolioToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu("More options", systemImage: "ellipsis") {
        menuLink("Manage portfolios", systemImage: "rectangle.stack", to: .workspace)
        Section("Planning") {
          NavigationLink(value: ToolsRoute.hub) {
            Label("All tools", systemImage: "wrench.and.screwdriver")
          }
          menuLink("Simulator", systemImage: "slider.horizontal.below.square.filled.and.square", to: .simulator)
          menuLink("Scenarios", systemImage: "arrow.triangle.branch", to: .scenarioPlanning)
          menuLink("Grow", systemImage: "chart.line.uptrend.xyaxis", to: .grow)
          menuLink("Retirement", systemImage: "beach.umbrella", to: .retire)
          menuLink("Terminal sizing", systemImage: "scope", to: .terminalPositions)
          menuLink("Crypto", systemImage: "bitcoinsign.circle", to: .crypto)
        }
        Section("Automation") {
          menuLink("Net worth forecast", systemImage: "chart.xyaxis.line", to: .netWorthForecast)
          menuLink("Smart screens", systemImage: "line.3.horizontal.decrease.circle", to: .smartScreens)
          menuLink("Rebalancing rules", systemImage: "scale.3d", to: .rebalancingRules)
          menuLink("Notifications", systemImage: "bell", to: .notifications)
        }
      }
      .accessibilityIdentifier("wealth.moreMenu")
    }
  }

  private func menuLink(
    _ title: LocalizedStringKey, systemImage: String, to route: PortfolioRootRoute
  ) -> some View {
    NavigationLink(value: route) { Label(title, systemImage: systemImage) }
  }
}

/// The tab's name at the leading edge, in the display face. The bar's own
/// title is off, but still names the back button of what is pushed.
private struct WealthTitleItem: ToolbarContent {
  var body: some ToolbarContent {
    if #available(iOS 26.0, *) {
      item.sharedBackgroundVisibility(.hidden)
    } else {
      item
    }
  }

  private var item: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      Text(AppTab.wealth.title)
        .typography(.displayTitle)
        .fixedSize()
        .foregroundStyle(AppTheme.Colors.foreground)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("wealth.title")
    }
  }
}

/// Wealth's switch, held under the bar so it is always in reach. A menu at
/// the accessibility text sizes, where three labels don't fit side by side.
private struct WealthSegmentPicker: View {
  let segments: [WealthSegment]
  @Binding var selection: WealthSegment
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize {
        picker.pickerStyle(.menu)
      } else {
        picker.pickerStyle(.segmented)
      }
    }
    .frame(maxWidth: 480)
    .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .center)
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    // Opaque: rows scroll under it.
    .background(AppTheme.Colors.pageBackground)
  }

  private var picker: some View {
    Picker("Wealth", selection: $selection) {
      ForEach(segments) { segment in
        segment.title.tag(segment)
      }
    }
    .accessibilityIdentifier("wealth.segment")
  }
}

private struct AutomationDestinationView: View {
  let destination: AutomationNavigationDestination

  var body: some View {
    switch destination {
    case let .smartScreen(id): SmartScreeningScreen(initialScreenID: id)
    case let .rebalancing(id): RebalancingRulesScreen(initialPortfolioID: id)
    case let .allocationDrift(id): AllocationDriftScreen(portfolioID: id)
    }
  }
}
