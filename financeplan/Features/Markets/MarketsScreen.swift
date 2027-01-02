import SwiftUI

/// Finviz-style markets overview: index strip, sector heat-map treemap,
/// top gainers/losers, and market headlines. Wealth's Markets segment; the
/// models live in `WealthRoot`, so a segment change keeps what is loaded.
struct MarketsScreen: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(WealthNavigation.self) private var wealth: WealthNavigation?
  let viewModel: MarketsViewModel
  let newsViewModel: MacroViewModel
  let moodViewModel: MarketMoodViewModel
  @State private var shareModel = MarketShareModel()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if let indices = viewModel.overview?.indices, !indices.isEmpty {
          MarketsIndexSection(indices: indices)
        }

        if let mood = moodViewModel.mood {
          MarketMoodCard(mood: mood)
        }

        if let overview = viewModel.overview {
          if !overview.heatmap.isEmpty {
            MarketsHeatmapCard(tiles: overview.heatmap)
          }
          if !overview.gainers.isEmpty || !overview.losers.isEmpty {
            MarketsMoversSection(
              gainers: overview.gainers,
              losers: overview.losers,
              // The image is drawn from the heat map's prices.
              canShare: !overview.heatmap.isEmpty
            )
          }
          if !newsViewModel.news.isEmpty {
            MacroNewsSection(news: newsViewModel.news)
          }
        } else if viewModel.isLoading {
          ProgressView("Loading markets…")
            .frame(maxWidth: .infinity)
            .padding(.vertical, 80)
        } else {
          ContentUnavailableView(
            "Markets are warming up",
            systemImage: "square.grid.3x3",
            description: Text("Market data is temporarily unavailable. Pull to refresh.")
          )
        }

        // Outside the figures' branch: these open with or without them.
        HubRowsCard(rows: MarketsHubModel.rows, userIsPro: true) { row in
          if case let .push(destination) = row.action { wealth?.path.append(destination) }
        }

        if let overview = viewModel.overview {
          Text("As of \(overview.asOf)")
            .font(.caption2)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
      }
      .padding()
    }
    .marketShare(shareModel)
    .vigilScreenBackground()
    .qScope(.markets)
    .refreshable {
      async let mood: Void = moodViewModel.load()
      await viewModel.load()
      await mood
    }
    // Again on return: the app can sit here from one close to the next.
    .task(id: scenePhase == .active) {
      if scenePhase == .active { await moodViewModel.load() }
    }
    // A tapped alert can land on this screen while it is already open.
    .onReceive(NotificationCenter.default.publisher(for: .openMarketMoodFromPushNotification)) { _ in
      Task { await moodViewModel.load() }
    }
    .task {
      if viewModel.overview == nil {
        await viewModel.load()
      }
      if newsViewModel.news.isEmpty {
        await newsViewModel.load(country: "US")
      }
    }
  }
}

/// The indices as plain rows: name, level, today's change.
private struct MarketsIndexSection: View {
  let indices: [MarketIndexQuote]

  var body: some View {
    PageSection(title: "Indices") {
      VStack(spacing: 0) {
        ForEach(indices) { index in
          if index.id != indices.first?.id { Divider() }
          MarketsIndexRow(index: index)
        }
      }
    }
  }
}

private struct MarketsIndexRow: View {
  let index: MarketIndexQuote
  @ScaledMetric(relativeTo: .subheadline) private var changeWidth: CGFloat = 72

  var body: some View {
    // Under each other where the text is too large for one line.
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppTheme.Spacing.sm) {
        name.lineLimit(1)
        Spacer(minLength: AppTheme.Spacing.sm)
        price
        change.frame(minWidth: changeWidth, alignment: .trailing)
      }
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        name
        HStack(spacing: AppTheme.Spacing.md) {
          price
          change
        }
      }
      .padding(.vertical, AppTheme.Spacing.sm)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private var name: some View {
    Text(verbatim: index.isProxy ? "\(index.label) (\(index.symbol))" : index.label)
      .font(.body)
      .foregroundStyle(AppTheme.Colors.foreground)
  }

  private var price: some View {
    Text(index.price, format: .number.precision(.fractionLength(2)))
      .font(.body.monospacedDigit())
      .foregroundStyle(AppTheme.Colors.foreground)
      .lineLimit(1)
  }

  private var change: some View {
    Text(verbatim: MoneyFormatter.percentPointsSigned(index.changePct, fractionDigits: 2))
      .font(.subheadline.weight(.semibold).monospacedDigit())
      .foregroundStyle(MarketsPalette.change(index.changePct))
      .lineLimit(1)
  }
}

enum MarketsPalette {
  /// The ends of a heat map's ramp. White text sits on them, and the app's
  /// gain and loss are light enough in dark mode to lose it, so both
  /// appearances use the light-mode value.
  static let gain = lightValue(AppTheme.Colors.gain)
  static let loss = lightValue(AppTheme.Colors.loss)
  static let neutral = Color(red: 0.25, green: 0.27, blue: 0.33)

  /// The color of a change printed with two decimals. One that prints as
  /// "0.00%" is neither a gain nor a loss.
  static func change(_ changePct: Double) -> Color {
    let shown = MoneyFormatter.roundedPoints(changePct, fractionDigits: 2)
    if shown == 0 { return .secondary }
    return shown > 0 ? AppTheme.Colors.gain : AppTheme.Colors.loss
  }

  private static func lightValue(_ color: Color) -> Color {
    Color(UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
  }

  /// Finviz-style red→neutral→green ramp clamped at ±3%.
  static func heat(_ changePct: Double) -> Color {
    let t = max(-1, min(1, changePct / 3))
    let target = t >= 0 ? gain : loss
    return neutral.blended(with: target, fraction: abs(t))
  }
}

extension Color {
  func blended(with other: Color, fraction: Double) -> Color {
    let from = UIColor(self)
    let to = UIColor(other)
    var fr: CGFloat = 0, fg: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
    var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
    from.getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
    to.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
    let f = CGFloat(max(0, min(1, fraction)))
    return Color(
      red: fr + (tr - fr) * f,
      green: fg + (tg - fg) * f,
      blue: fb + (tb - fb) * f
    )
  }
}
