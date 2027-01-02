import SwiftUI
import Factory
import StockPlanShared

/// Screens only Wealth opens; they read its own models. Value-based, like
/// every link on the tab, so a push or link can clear what is open.
nonisolated enum WealthRoute: Hashable, Sendable {
  case onePage
  /// One stock's Cadence tab, opened from the zones list.
  case cadenceStock(symbol: String, isHeld: Bool)
  case dipFinder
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
      .tabTitle(AppTab.wealth.title)
      .navigationDestination(for: WealthRoute.self) { route in
        switch route {
        case .onePage:
          PortfolioOnePageScreen(viewModel: portfolioViewModel)
        case let .cadenceStock(symbol, isHeld):
          CadenceStockScreen(symbol: symbol, isHeld: isHeld)
        case .dipFinder:
          DipFinderScreen()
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
      CadenceZonesScreen(scope: $navigation.cadenceScope, moodViewModel: moodViewModel)
    case .markets:
      MarketsScreen(viewModel: marketsViewModel, newsViewModel: newsViewModel, moodViewModel: moodViewModel)
    }
  }

  /// One menu beside the +: with more buttons than this, iOS moves the + into
  /// an overflow menu, the more so in Portuguese.
  @ToolbarContentBuilder private var portfolioToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu("More options", systemImage: "ellipsis") {
        NavigationLink(value: WealthRoute.onePage) {
          Label("One-page view", systemImage: "list.bullet.rectangle")
        }
        if WealthSegment.menuHoldsDipFinder(showsCadence: cadenceStore.showsSegment) {
          NavigationLink(value: WealthRoute.dipFinder) {
            Label { Text(verbatim: DipFinderScreen.name) } icon: { Image(systemName: "chart.line.downtrend.xyaxis") }
          }
        }
        // A Pro one opens its own gate: a paywall sheet can't come from a menu
        // that is closing.
        ForEach(WealthMenuModel.rows) { row in
          if case let .push(destination) = row.action {
            NavigationLink(value: destination) {
              Label { Text(row.title) } icon: { Image(systemName: row.systemImage) }
            }
          }
        }
      }
      .accessibilityIdentifier("wealth.moreMenu")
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
        HeadingMenu(name: "Wealth", current: selection.title, selection: $selection) { options }
      } else {
        Picker("Wealth", selection: $selection) { options }
          .pickerStyle(.segmented)
      }
    }
    .accessibilityIdentifier("wealth.segment")
    .frame(maxWidth: 480, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .center)
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    // Opaque: rows scroll under it.
    .background(AppTheme.Colors.pageBackground)
  }

  private var options: some View {
    ForEach(segments) { segment in
      segment.title.tag(segment)
    }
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
