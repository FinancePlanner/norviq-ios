import Factory
import StockPlanShared
import SwiftUI

/// The Cadence tab on a stock: where its price sits against its own history,
/// and the prices where each zone starts. Loads its own detail from
/// `CadenceStore`, so any screen with a symbol can host it.
struct CadenceStockTab: View {
  let symbol: String
  /// The quote's currency; nil shows plain numbers rather than a guessed "$".
  let currencyCode: String?
  /// An open position: the sweep already reads it, so a pending answer
  /// means missing price history, not a stock Cadence doesn't follow.
  let isHeld: Bool
  let isPro: Bool
  let onShowPaywall: () -> Void

  /// A price in the quote's currency, or a plain number when it is unknown
  /// (never MoneyFormatter's missing-currency mark).
  nonisolated static func price(
    _ value: Double, currencyCode: String?, locale: Locale = MoneyFormatter.defaultLocale
  ) -> String {
    guard MoneyFormatter.resolvedCode(currencyCode) != nil else {
      return value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }
    return MoneyFormatter.string(value, currencyCode: currencyCode, locale: locale)
  }

  @InjectedObservable(\Container.cadenceStore) private var store
  @State private var detail: CadenceStockDetailDTO?
  @State private var loadError: String?
  @State private var timeframe = "M"
  @State private var watchlist: WatchlistAdd = .idle

  enum WatchlistAdd: Equatable {
    case idle, adding, added, failed
  }

  /// Monthly first: it is the free one and the only one with valuation.
  static let timeframes = ["M", "W", "Q", "Y"]

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
      if let detail {
        CadenceStockTabContent(
          detail: detail,
          timeframe: $timeframe,
          currencyCode: currencyCode,
          isHeld: isHeld,
          isPro: isPro,
          watchlist: watchlist,
          onShowPaywall: onShowPaywall,
          onAddToWatchlist: { Task { await addToWatchlist() } },
          onRefresh: { Task { await load(refresh: true) } }
        )
      } else if let loadError {
        errorCard(loadError)
      } else {
        GlassCard {
          ProgressView()
            .frame(maxWidth: .infinity, minHeight: 120)
        }
        .accessibilityLabel("Loading Cadence")
      }
    }
    // `.contain` first: an identifier on a plain container is copied onto
    // every child and would replace their own (cadence.headline, …).
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("cadence.stockTab")
    .task(id: "\(symbol)#\(store.generation)") { await load(refresh: false) }
    // A purchase (or a lapse) changes which timeframes the server unlocks.
    .onChange(of: isPro) { _, nowPro in
      if !nowPro { timeframe = "M" }
      Task { await load(refresh: true) }
    }
  }

  private func errorCard(_ message: String) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        Text("Couldn't load Cadence").typography(.small, weight: .semibold)
        Text(verbatim: message)
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
        Button("Try again") {
          Task { await load(refresh: true) }
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: Loading

  private func load(refresh: Bool) async {
    loadError = nil
    do {
      detail = try await store.detail(for: symbol, refresh: refresh)
    } catch {
      if CadenceStore.isCancellation(error) { return }
      loadError = error.localizedDescription
    }
  }

  private func addToWatchlist() async {
    watchlist = .adding
    do {
      _ = try await Container.shared.stockService().createWatchlistItem(
        WatchlistItemRequest(symbol: symbol.uppercased()),
        watchlistListId: nil
      )
      watchlist = .added
      // The watchlist list now has one more symbol.
      store.invalidate()
    } catch {
      // Already on the watchlist: the sweep will reach it all the same.
      watchlist = (error as? any HTTPClientError)?.statusCode == 409 ? .added : .failed
    }
  }
}

/// The tab's cards for one loaded detail. Split from the loader so previews
/// and screenshots can render any detail without a server.
struct CadenceStockTabContent: View {
  let detail: CadenceStockDetailDTO
  @Binding var timeframe: String
  let currencyCode: String?
  var isHeld = false
  let isPro: Bool
  var watchlist: CadenceStockTab.WatchlistAdd = .idle
  let onShowPaywall: () -> Void
  var onAddToWatchlist: () -> Void = {}
  var onRefresh: () -> Void = {}
  @State private var shareRequest: CadenceShareRequest?

  private var symbol: String { detail.symbol }

  var body: some View {
    let model = CadenceStockTabModel(detail: detail, timeframe: timeframe, isPro: isPro)
    VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
      if model.state != .notCovered {
        HStack(spacing: AppTheme.Spacing.sm) {
          CadenceStockTimeframePicker(selection: $timeframe, isPro: isPro, onLocked: onShowPaywall)
          if let shareable {
            shareButton(shareable)
          }
        }
        .cadenceShareSheet($shareRequest)
      }
      content(model)

      Text("Norviq is a planning and organization tool. Not financial advice.")
        .typography(.nano)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private func content(_ model: CadenceStockTabModel) -> some View {
    switch model.state {
    case .notCovered:
      notCoveredCard
    case .locked:
      messageCard(
        title: "Part of Pro",
        body: Text("Weekly, quarterly and yearly zones come with Pro. The monthly zone stays free."),
        action: ("See Pro", onShowPaywall)
      )
    case .updatingPlan:
      messageCard(
        title: "Updating your plan",
        body: Text("Your Pro timeframes are on their way. Try again in a moment."),
        action: ("Try again", onRefresh)
      )
    case .noReading:
      messageCard(
        title: "No reading yet",
        body: model.noReadingNote.map { Text(verbatim: $0) }
          ?? Text("This timeframe needs more price history before Cadence can place it."),
        action: nil
      )
    case .ready:
      if let headline = model.headline {
        CadenceStockHeadlineCard(headline: headline)
      }
      GlassCard {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
          CadenceZoneChart(
            points: model.chartPoints,
            levels: model.levels,
            isGolden: model.headline?.isGolden ?? false,
            currencyCode: currencyCode
          )
          if !model.levels.isEmpty {
            Text("Lines show where each zone starts at today's figures.")
              .typography(.nano)
              .foregroundStyle(AppTheme.Colors.secondaryText)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      if !model.levels.isEmpty {
        levelsCard(model.levels)
      }
      if !model.reasons.isEmpty {
        reasonsCard(model)
      }
      if let trend = model.trendBadge {
        GlassCard {
          HStack {
            Text("Price trend says")
              .typography(.small, weight: .semibold)
            Spacer()
            CadenceZoneBadge(kind: trend, size: .small, allowsGold: false)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
  }

  /// The image is monthly, so only Month offers it: sharing from Week must
  /// not hand over a different reading from the one on screen.
  private var shareable: CadenceShareRequest? {
    timeframe == "M" ? CadenceShareRequest(detail: detail) : nil
  }

  private func shareButton(_ request: CadenceShareRequest) -> some View {
    Button { shareRequest = request } label: {
      Image(systemName: "square.and.arrow.up")
        .foregroundStyle(AppTheme.Colors.tint)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Share Cadence card")
    .accessibilityIdentifier("cadence.share")
  }

  private func levelsCard(_ levels: [CadenceStockTabModel.Level]) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        Text("Where zones start")
          .typography(.small, weight: .semibold)
          .accessibilityAddTraits(.isHeader)
        ForEach(levels, id: \.kind) { level in
          let price = CadenceStockTab.price(level.price, currencyCode: currencyCode)
          let text = level.isUpper ? String(localized: "above \(price)") : String(localized: "below \(price)")
          ViewThatFits(in: .horizontal) {
            HStack {
              CadenceZoneBadge(kind: level.kind, size: .small, allowsGold: false)
              Spacer()
              Text(verbatim: text).typography(.small).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
              CadenceZoneBadge(kind: level.kind, size: .small, allowsGold: false)
              Text(verbatim: text).typography(.small).monospacedDigit()
            }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: "\(CadenceZoneStyle.of(level.kind).title) \(text)"))
        }
      }
    }
  }

  private func reasonsCard(_ model: CadenceStockTabModel) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        Text("Why")
          .typography(.small, weight: .semibold)
          .accessibilityAddTraits(.isHeader)
        ForEach(model.reasons, id: \.label) { reason in
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text(verbatim: reason.label)
              .typography(.caption, weight: .semibold)
            Text(verbatim: reason.text)
              .typography(.small)
              .monospacedDigit()
              .fixedSize(horizontal: false, vertical: true)
            if let stale = reason.staleNote {
              Text(verbatim: stale)
                .typography(.nano)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .accessibilityElement(children: .combine)
        }
        if let note = model.disagreeNote {
          Label {
            Text(verbatim: note)
          } icon: {
            Image(systemName: "info.circle")
          }
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var notCoveredCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        Text("Cadence hasn't read \(symbol) yet")
          .typography(.small, weight: .semibold)
        if isHeld {
          // Pending while held means no stored prices yet: the daily price
          // fetch hasn't reached it, not too short a history.
          Text("Cadence has no price history for \(symbol) yet. Prices are fetched once a day, and the reading follows within 6 hours.")
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          watchlistPrompt
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder private var watchlistPrompt: some View {
    switch watchlist {
    case .added:
      Text("On your watchlist. Zones appear after the next update, once there is enough price history.")
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    default:
      Text("Cadence reads the stocks you hold or watch, every 6 hours. Add this one to your watchlist and Cadence reads it at the next update.")
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
      if watchlist == .failed {
        Text("Couldn't add it. Try again.")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.warning)
          .fixedSize(horizontal: false, vertical: true)
      }
      Button {
        onAddToWatchlist()
      } label: {
        if watchlist == .adding {
          ProgressView()
        } else {
          Text("Add to watchlist")
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(watchlist == .adding)
      .accessibilityIdentifier("cadence.addToWatchlist")
    }
  }

  private func messageCard(
    title: LocalizedStringKey,
    body: Text,
    action: (LocalizedStringKey, () -> Void)?
  ) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        Text(title).typography(.small, weight: .semibold)
        body
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
        if let action {
          Button(action.0, action: action.1)
            .buttonStyle(.bordered)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

}

/// The zone headline: badge, how today's price compares with its history,
/// and the basis. The only gold besides the chart marker is this card's
/// hairline, when the zone is 4x or 3x.
struct CadenceStockHeadlineCard: View {
  let headline: CadenceStockTabModel.Headline

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        CadenceZoneBadge(kind: headline.kind)
        if let explanation = headline.explanation {
          Text(verbatim: explanation)
            .typography(.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let comparison = headline.comparison {
          Text(verbatim: comparison)
            .typography(.body, weight: .semibold)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let previous = headline.previousNote {
          Text(verbatim: previous)
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: AppTheme.Spacing.sm) { basis; asOf }
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) { basis; asOf }
        }
        if let note = headline.guardNote {
          Label { Text(verbatim: note) } icon: { Image(systemName: "shield") }
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let note = headline.guardUncheckedNote {
          Label { Text(verbatim: note) } icon: { Image(systemName: "questionmark.circle") }
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .overlay {
      if headline.isGolden {
        RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
          .strokeBorder(AppTheme.Colors.secondaryTint, lineWidth: 1)
          .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("cadence.headline")
  }

  private var basis: some View {
    Text(verbatim: headline.basisLabel)
      .typography(.caption, weight: .semibold)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  @ViewBuilder private var asOf: some View {
    if let date = headline.asOf {
      AsOfText(date)
    }
  }
}

/// M, W, Q, Y. The last three are Pro; a free user's tap opens the paywall.
struct CadenceStockTimeframePicker: View {
  @Binding var selection: String
  let isPro: Bool
  let onLocked: () -> Void

  var body: some View {
    // Scrolls sideways when the largest text sizes no longer fit four chips.
    ScrollView(.horizontal, showsIndicators: false) {
      chips
    }
  }

  private var chips: some View {
    HStack(spacing: AppTheme.Spacing.sm) {
      ForEach(CadenceStockTab.timeframes, id: \.self) { tf in
        let locked = tf != "M" && !isPro
        Button {
          if locked {
            onLocked()
          } else {
            selection = tf
          }
        } label: {
          HStack(spacing: AppTheme.Spacing.xs) {
            Text(Self.title(tf))
              .lineLimit(1)
            if locked {
              Image(systemName: "lock.fill")
                .imageScale(.small)
                .accessibilityHidden(true)
            }
          }
          .typography(.caption, weight: .semibold)
          .fixedSize()
          .padding(.horizontal, AppTheme.Spacing.md)
          .padding(.vertical, AppTheme.Spacing.sm)
          .foregroundStyle(selection == tf ? AppTheme.Colors.onTint : AppTheme.Colors.foreground)
          .background(
            selection == tf ? AnyShapeStyle(AppTheme.Colors.tint) : AnyShapeStyle(Color.secondary.opacity(0.12)),
            in: Capsule()
          )
          // Drawn smaller than it can be tapped.
          .frame(minHeight: 44)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == tf ? .isSelected : [])
        // A value, not a hint: hints can be switched off, and the lock must
        // be heard. Its icon is hidden from VoiceOver.
        .accessibilityValue(locked ? Text("Part of Pro") : Text(verbatim: ""))
        .accessibilityIdentifier("cadence.timeframe.\(tf)")
      }
    }
  }

  static func title(_ tf: String) -> LocalizedStringKey {
    switch tf {
    case "W": "Week"
    case "Q": "Quarter"
    case "Y": "Year"
    default: "Month"
    }
  }
}
