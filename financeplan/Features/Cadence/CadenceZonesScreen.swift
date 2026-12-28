import Factory
import StockPlanShared
import SwiftUI

/// Where each held or watched stock sits now, grouped by zone, deepest
/// first. A row opens that stock's Cadence tab.
struct CadenceZonesScreen: View {
  static let name = "Cadence"
  @InjectedObservable(\Container.cadenceStore) private var store
  @State private var scope: CadenceListScope = .holdings
  @State private var items: [CadenceListItemDTO]?
  @State private var loadError: String?
  @State private var isOff = false
  @State private var moodViewModel = MarketMoodViewModel()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
        // "Cadence" is the product name: never looked up in the catalog,
        // where the same key means frequency.
        VigilPageHeader(
          watch: .wealthPlan,
          verbatimTitle: Self.name,
          verbatimSubtitle: String(localized: "Where each of your stocks sits against its own history.")
        )

        Picker("Show", selection: $scope) {
          Text("Holdings").tag(CadenceListScope.holdings)
          // Its own key: the shared "Watchlist" key reads "Lista de seguimento"
          // in pt-PT, while Cadence's copy says "lista de observação".
          Text(String(localized: "cadence.scope.watchlist", defaultValue: "Watchlist"))
            .tag(CadenceListScope.watchlist)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("cadence.scope")

        if let mood = moodViewModel.mood {
          MarketMoodLine(mood: mood)
        }

        content

        Text("Norviq is a planning and organization tool. Not financial advice.")
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding()
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .vigilScreenBackground()
    .vigilNavigationTitle(Self.name)
    .vigilInlineNavigationBar()
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("cadence.zonesScreen")
    // Never show one scope's rows under the other while it loads.
    .onChange(of: scope) {
      items = nil
      loadError = nil
    }
    .task(id: "\(scope.rawValue)#\(store.generation)") { await load(refresh: false) }
    .task { await moodViewModel.load() }
    .refreshable {
      async let mood: Void = moodViewModel.load()
      await load(refresh: true)
      await mood
    }
  }

  @ViewBuilder private var content: some View {
    if isOff {
      note("Cadence isn't on for your account yet.")
    } else if let items {
      let model = CadenceZonesModel(items: items)
      if model.isEmpty {
        note(
          scope == .watchlist
            ? "Add stocks to your watchlist to see where each one sits."
            : "Stocks you hold appear here once Cadence has read them."
        )
      } else {
        CadenceZonesList(model: model, isHeld: scope == .holdings)
      }
    } else if let loadError {
      GlassCard {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
          Text("Couldn't load Cadence").typography(.small, weight: .semibold)
          Text(verbatim: loadError)
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
          Button("Try again") { Task { await load(refresh: true) } }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    } else {
      ProgressView()
        .frame(maxWidth: .infinity, minHeight: 160)
    }
  }

  private func note(_ text: LocalizedStringKey) -> some View {
    GlassCard {
      Text(text)
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityIdentifier("cadence.zonesNote")
  }

  private func load(refresh: Bool) async {
    if store.needsProbe {
      await store.load()
    }
    if store.availability == .unavailable {
      isOff = true
      return
    }
    loadError = nil
    let requested = scope
    do {
      let loaded = try await store.zones(scope: requested, refresh: refresh)
      // A slow answer for the scope just left must not land under the new one.
      guard requested == scope else { return }
      items = loaded
      isOff = false
    } catch {
      if CadenceStore.isCancellation(error) { return }
      if CadenceStore.isFeatureOff(error) {
        isOff = true
      } else {
        items = nil
        loadError = error.localizedDescription
      }
    }
  }
}

/// The zone sections and the symbols still waiting for a reading.
struct CadenceZonesList: View {
  let model: CadenceZonesModel
  /// Holdings scope: the opened stock tab won't offer "Add to watchlist".
  let isHeld: Bool

  var body: some View {
    ForEach(model.sections) { section in
      sectionView(section)
    }
    if !model.pending.isEmpty {
      pendingView(model.pending)
    }
  }

  private func sectionView(_ section: CadenceZonesModel.Section) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
      HStack {
        // The golden sections' header chip keeps its gold: it marks where
        // these stocks are now.
        CadenceZoneBadge(kind: section.kind)
        Spacer()
        Text(verbatim: "\(section.rows.count)")
          .typography(.caption, weight: .semibold)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .accessibilityHidden(true)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      .accessibilityIdentifier("cadence.section.\(section.kind.rawValue)")

      GlassCard(padding: 0) {
        VStack(spacing: 0) {
          ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 { Divider().padding(.leading, AppTheme.Spacing.lg) }
            NavigationLink(value: ToolsRoute.cadenceStock(symbol: row.symbol, isHeld: isHeld)) {
              CadenceZoneRow(row: row)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cadence.row.\(row.symbol)")
          }
        }
      }
    }
  }

  private func pendingView(_ rows: [CadenceZonesModel.Row]) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
      Text("Waiting for a reading")
        .typography(.small, weight: .semibold)
        .accessibilityAddTraits(.isHeader)
      GlassCard(padding: 0) {
        VStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 { Divider().padding(.leading, AppTheme.Spacing.lg) }
            CadenceZoneRow(row: row)
          }
        }
      }
      Text("Cadence reads these every 6 hours, once there is enough price history.")
        .typography(.nano)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// One symbol in the zones list: ticker, zone chip, basis and any note, then
/// the close. Stacks at large text sizes.
struct CadenceZoneRow: View {
  let row: CadenceZonesModel.Row

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppTheme.Spacing.md) {
        labels
        Spacer(minLength: AppTheme.Spacing.sm)
        price
        chevron
      }
      HStack(spacing: AppTheme.Spacing.md) {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
          labels
          price
        }
        Spacer(minLength: 0)
        chevron
      }
    }
    .padding(.horizontal, AppTheme.Spacing.lg)
    .padding(.vertical, AppTheme.Spacing.md)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var labels: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      HStack(spacing: AppTheme.Spacing.sm) {
        // One line: a wrapped ticker ("AMZ/N") would let the side-by-side
        // layout "fit", so large text would never stack the row.
        Text(verbatim: row.symbol)
          .typography(.small, weight: .semibold)
          .lineLimit(1)
          .fixedSize()
        // Plain: the section header already carries the gold.
        if row.basisLabel != nil {
          CadenceZoneBadge(kind: row.kind, size: .small, allowsGold: false)
        }
      }
      if let basis = row.basisLabel {
        Text(verbatim: basis)
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      if let note = row.note {
        Text(verbatim: note)
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder private var price: some View {
    if let close = row.close {
      Text(verbatim: CadenceStockTab.price(close, currencyCode: nil))
        .typography(.small)
        .monospacedDigit()
    }
  }

  @ViewBuilder private var chevron: some View {
    if row.basisLabel != nil {
      Image(systemName: "chevron.right")
        .imageScale(.small)
        .foregroundStyle(.tertiary)
        .accessibilityHidden(true)
    }
  }
}

/// One stock's Cadence tab on its own screen, opened from the zones list.
/// Watchlist symbols have no portfolio record, so stock detail can't host it.
struct CadenceStockScreen: View {
  let symbol: String
  let isHeld: Bool
  @InjectedObservable(\Container.billingManager) private var billingManager
  @State private var isPaywallPresented = false

  var body: some View {
    ScrollView {
      VStack(spacing: AppTheme.Spacing.lg) {
        VigilPageHeader(watch: .wealth, verbatimTitle: symbol, verbatimSubtitle: "Cadence", titleStyle: .title)
        CadenceStockTab(
          symbol: symbol,
          currencyCode: nil,
          isHeld: isHeld,
          isPro: billingManager.isPro,
          onShowPaywall: { isPaywallPresented = true }
        )
      }
      .padding(.horizontal, AppTheme.Spacing.lg)
      .padding(.vertical, AppTheme.Spacing.xl)
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .background(AppTheme.Colors.pageBackground.ignoresSafeArea())
    .vigilNavigationTitle(symbol)
    .vigilInlineNavigationBar()
    .sheet(isPresented: $isPaywallPresented) {
      PaywallView(billingManager: billingManager)
    }
  }
}
