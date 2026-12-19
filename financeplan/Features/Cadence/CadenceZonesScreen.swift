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
          Text("Watchlist").tag(CadenceListScope.watchlist)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("cadence.scope")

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
    .task(id: scope) { await load(refresh: false) }
    .refreshable { await load(refresh: true) }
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
        ForEach(model.sections) { section in
          sectionView(section)
        }
        if !model.pending.isEmpty {
          pendingView(model.pending)
        }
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
            NavigationLink(value: ToolsRoute.cadenceStock(symbol: row.symbol, isHeld: scope == .holdings)) {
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
    if store.availability == .unknown {
      await store.load()
    }
    if store.availability == .unavailable {
      isOff = true
      return
    }
    loadError = nil
    do {
      items = try await store.zones(scope: scope, refresh: refresh)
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

/// One symbol in the zones list: ticker, basis and any note, then the close.
struct CadenceZoneRow: View {
  let row: CadenceZonesModel.Row

  var body: some View {
    HStack(spacing: AppTheme.Spacing.md) {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        Text(verbatim: row.symbol)
          .typography(.small, weight: .semibold)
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
      Spacer(minLength: AppTheme.Spacing.sm)
      if let close = row.close {
        Text(verbatim: CadenceStockTab.price(close, currencyCode: nil))
          .typography(.small)
          .monospacedDigit()
      }
      if row.basisLabel != nil {
        Image(systemName: "chevron.right")
          .imageScale(.small)
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
    }
    .padding(.horizontal, AppTheme.Spacing.lg)
    .padding(.vertical, AppTheme.Spacing.md)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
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
