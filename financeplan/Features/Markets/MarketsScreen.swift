import SwiftUI

/// Finviz-style markets overview: index strip, sector heat-map treemap,
/// top gainers/losers, and market headlines.
struct MarketsScreen: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.scenePhase) private var scenePhase
  @State private var viewModel = MarketsViewModel()
  @State private var newsViewModel = MacroViewModel()
  @State private var moodViewModel = MarketMoodViewModel()
  @State private var shareModel = MarketShareModel()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        VigilPageHeader(
          watch: .wealth,
          title: "Markets"
        )

        if let mood = moodViewModel.mood {
          MarketMoodCard(mood: mood)
        }

        NavigationLink {
          MarketSentimentScreen()
        } label: {
          linkRow("Retail sentiment", systemImage: "bubble.left.and.bubble.right")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("markets.retailSentimentLink")

        NavigationLink {
          CompareCompaniesScreen()
        } label: {
          linkRow("Compare companies", systemImage: "square.split.2x1")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("markets.compareCompaniesLink")

        if let overview = viewModel.overview {
          if !overview.indices.isEmpty {
            indexStrip(overview.indices)
          }
          if !overview.heatmap.isEmpty {
            MarketsHeatmapCard(tiles: overview.heatmap)
          }
          if !overview.gainers.isEmpty || !overview.losers.isEmpty {
            MarketsMoversCard(
              gainers: overview.gainers,
              losers: overview.losers,
              // The image is drawn from the heat map's prices.
              canShare: !overview.heatmap.isEmpty
            )
          }
          if !newsViewModel.news.isEmpty {
            MacroNewsCard(news: newsViewModel.news)
          }
          Text("As of \(overview.asOf)")
            .font(.caption2)
            .foregroundStyle(.tertiary)
        } else if viewModel.isLoading {
          ProgressView("Loading markets…")
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else {
          ContentUnavailableView(
            "Markets are warming up",
            systemImage: "square.grid.3x3",
            description: Text(viewModel.errorMessage ?? "Market data is temporarily unavailable. Pull to refresh.")
          )
        }
      }
      .padding()
    }
    .marketShare(shareModel)
    .vigilScreenBackground()
    .vigilNavigationTitle("Markets")
    .qScope(.markets)
    .vigilInlineNavigationBar()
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

  private func linkRow(_ title: LocalizedStringKey, systemImage: String) -> some View {
    HStack {
      Label(title, systemImage: systemImage)
        .font(.subheadline.weight(.semibold))
      Spacer()
      Image(systemName: "chevron.right")
        .font(.caption)
        .foregroundStyle(.tertiary)
    }
    .padding()
    .background(.thinMaterial, in: .rect(cornerRadius: AppTheme.Radius.control))
  }

  private func indexStrip(_ indices: [MarketIndexQuote]) -> some View {
    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
      ForEach(indices) { index in
        VStack(alignment: .leading, spacing: 4) {
          Text(index.isProxy ? "\(index.label) (\(index.symbol))" : index.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Text(index.price, format: .number.precision(.fractionLength(2)))
            .font(.headline.monospacedDigit())
          Text(verbatim: MoneyFormatter.percentPointsSigned(index.changePct, fractionDigits: 2))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(MarketsPalette.change(index.changePct))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
      }
    }
  }
}

enum MarketsPalette {
  static let gain = Color(red: 0.03, green: 0.60, blue: 0.51)
  static let loss = Color(red: 0.95, green: 0.21, blue: 0.27)
  static let neutral = Color(red: 0.25, green: 0.27, blue: 0.33)

  /// The color of a change printed with two decimals. One that prints as
  /// "0.00%" is neither a gain nor a loss.
  static func change(_ changePct: Double) -> Color {
    let shown = MoneyFormatter.roundedPoints(changePct, fractionDigits: 2)
    if shown == 0 { return .secondary }
    return shown > 0 ? gain : loss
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

// MARK: - Card header

/// Title, detail and share button in one row. Where that would break the title
/// (long translations, large text), the detail goes below.
private struct MarketsCardHeader<Detail: View>: View {
  let title: LocalizedStringResource
  let share: MarketShareCard?
  @ViewBuilder let detail: Detail

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        titleText.fixedSize()
        Spacer()
        detail.fixedSize(horizontal: true, vertical: false)
        shareButton
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          titleText
          Spacer()
          shareButton
        }
        detail
      }
    }
  }

  private var titleText: some View {
    Text(title).font(.headline)
  }

  @ViewBuilder private var shareButton: some View {
    if let share {
      MarketShareButton(card: share, title: title)
    }
  }
}

// MARK: - Heat-map card

struct MarketsHeatmapCard: View {
  let tiles: [MarketHeatmapTile]
  @State private var selected: MarketHeatmapTile?

  private var sortedTiles: [MarketHeatmapTile] {
    tiles.sorted { $0.marketCap > $1.marketCap }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      MarketsCardHeader(title: "Heat-map", share: .heatmap) {
        Text("size = cap · color = today")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }

      GeometryReader { proxy in
        let items = sortedTiles
        let frames = SquarifiedTreemap.frames(
          weights: items.map(\.marketCap),
          in: CGRect(origin: .zero, size: proxy.size)
        )
        ZStack(alignment: .topLeading) {
          ForEach(Array(items.enumerated()), id: \.element.id) { index, tile in
            let frame = frames[index]
            MarketsHeatTile(tile: tile, frame: frame)
              .onTapGesture { selected = tile }
          }
        }
      }
      .frame(height: 380)
      .clipShape(RoundedRectangle(cornerRadius: 12))

      if let selected {
        HStack(spacing: 6) {
          Text(selected.symbol).font(.caption.weight(.bold).monospaced())
          Text(selected.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          Spacer()
          Text(verbatim: MoneyFormatter.percentPointsSigned(selected.changePct, fractionDigits: 2))
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(MarketsPalette.change(selected.changePct))
          Text("· \(selected.sector)")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .transition(.opacity)
      }
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.thinMaterial)
    .clipShape(RoundedRectangle(cornerRadius: 16))
    .appAnimation(AppMotion.state, value: selected)
  }
}

private struct MarketsHeatTile: View {
  let tile: MarketHeatmapTile
  let frame: CGRect

  var body: some View {
    RoundedRectangle(cornerRadius: 2)
      .fill(MarketsPalette.heat(tile.changePct))
      .overlay {
        if frame.width > 34, frame.height > 24 {
          VStack(spacing: 1) {
            Text(tile.symbol)
              .font(.system(size: min(13, max(8, frame.width / 5)), weight: .bold))
            if frame.height > 40 {
              Text(verbatim: MoneyFormatter.percentPointsSigned(tile.changePct))
                .font(.system(size: min(10, max(7, frame.width / 7)), weight: .semibold))
                .opacity(0.9)
            }
          }
          .foregroundStyle(.white)
          .minimumScaleFactor(0.6)
          .lineLimit(1)
          .padding(1)
        }
      }
      .frame(width: max(frame.width - 1, 1), height: max(frame.height - 1, 1))
      .position(x: frame.midX, y: frame.midY)
      .accessibilityLabel(Text(verbatim: "\(tile.symbol), \(MoneyFormatter.percentPointsSigned(tile.changePct, fractionDigits: 2))"))
  }
}

// MARK: - Movers card

struct MarketsMoversCard: View {
  let gainers: [MarketMover]
  let losers: [MarketMover]
  let canShare: Bool
  @State private var showingGainers = true

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      MarketsCardHeader(title: "Movers", share: canShare ? .movers : nil) {
        Picker("Movers", selection: $showingGainers) {
          Text("Gainers").tag(true)
          Text("Losers").tag(false)
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
      }

      ForEach((showingGainers ? gainers : losers).prefix(8)) { mover in
        HStack(spacing: 10) {
          Text(mover.symbol)
            .font(.subheadline.weight(.bold).monospaced())
            .frame(width: 64, alignment: .leading)
          Text(mover.name)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer()
          VStack(alignment: .trailing, spacing: 1) {
            Text(mover.price, format: .number.precision(.fractionLength(2)))
              .font(.subheadline.monospacedDigit())
            Text(verbatim: MoneyFormatter.percentPointsSigned(mover.changePct, fractionDigits: 2))
              .font(.caption.weight(.semibold).monospacedDigit())
              .foregroundStyle(MarketsPalette.change(mover.changePct))
          }
        }
        .padding(.vertical, 3)
      }

      if canShare {
        Text("The shared image shows the biggest moves among the 150 largest US companies.")
          .font(.caption2)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.thinMaterial)
    .clipShape(RoundedRectangle(cornerRadius: 16))
  }
}
