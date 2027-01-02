import SwiftUI
import UIKit

/// The largest US companies as a treemap. A tile's text is never smaller
/// than 11 points: one too small for that shows its colour only, and a tap
/// (or VoiceOver) still names it.
struct MarketsHeatmapCard: View {
  let tiles: [MarketHeatmapTile]
  @State private var selected: MarketHeatmapTile?
  /// How much larger than standard the reader's text is.
  @ScaledMetric(relativeTo: .caption2) private var textScale: CGFloat = 1

  private var sortedTiles: [MarketHeatmapTile] {
    tiles.sorted { $0.marketCap > $1.marketCap }
  }

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        MarketsSectionHeader(title: "Heat-map", share: .heatmap) {
          Text("size = cap · color = today")
            .font(.caption2)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }

        GeometryReader { proxy in
          let items = sortedTiles
          let frames = SquarifiedTreemap.frames(
            weights: items.map(\.marketCap),
            in: CGRect(origin: .zero, size: proxy.size)
          )
          ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, tile in
              MarketsHeatTile(tile: tile, frame: frames[index], textScale: textScale) { selected = tile }
            }
          }
        }
        .frame(height: 380)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))

        if let selected {
          MarketsHeatSelection(tile: selected)
            .transition(.opacity)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .appAnimation(AppMotion.state, value: selected)
  }
}

/// The tapped tile in words.
private struct MarketsHeatSelection: View {
  let tile: MarketHeatmapTile

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppTheme.Spacing.sm) {
        symbol
        name.lineLimit(1)
        Spacer(minLength: 0)
        change
        sector.lineLimit(1)
      }
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        HStack(spacing: AppTheme.Spacing.sm) {
          symbol
          change
        }
        name
        sector
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var symbol: some View {
    Text(verbatim: tile.symbol)
      .font(.caption.weight(.bold).monospaced())
      .foregroundStyle(AppTheme.Colors.foreground)
  }

  private var name: some View {
    Text(verbatim: tile.name)
      .font(.caption)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private var change: some View {
    Text(verbatim: MoneyFormatter.percentPointsSigned(tile.changePct, fractionDigits: 2))
      .font(.caption.weight(.semibold).monospacedDigit())
      .foregroundStyle(MarketsPalette.change(tile.changePct))
  }

  private var sector: some View {
    Text(verbatim: tile.sector)
      .font(.caption2)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }
}

/// The text sizes a heat-map tile has room for, measured rather than guessed
/// from its width: "V" fits where "GOOGL" does not.
nonisolated struct HeatTileLabel: Equatable {
  static let minimum: CGFloat = 11

  let symbolSize: CGFloat
  /// Nil when only the symbol fits.
  let changeSize: CGFloat?

  /// Nil when not even the symbol fits at `minimum`.
  init?(symbol: String, change changeText: String, size: CGSize, textScale: CGFloat = 1) {
    let width = size.width - 4
    let height = size.height - 2
    func fitted(_ text: String, weight: UIFont.Weight, wanted: CGFloat) -> CGFloat? {
      let font = UIFont.systemFont(ofSize: Self.minimum, weight: weight)
      let needed = (text as NSString).size(withAttributes: [.font: font]).width
      guard needed > 0, needed <= width else { return nil }
      return min(wanted, Self.minimum * width / needed)
    }

    let wanted = min(17, max(Self.minimum, size.width / 5)) * textScale
    guard Self.minimum * 1.2 <= height, let symbolFit = fitted(symbol, weight: .bold, wanted: wanted) else { return nil }
    let alone = max(Self.minimum, min(symbolFit, height / 1.2))

    let wantedChange = min(13, max(Self.minimum, size.width / 7)) * textScale
    if Self.minimum * 2 * 1.2 + 1 <= height, let changeFit = fitted(changeText, weight: .semibold, wanted: wantedChange) {
      // Two lines share the height in proportion, neither under the minimum.
      let room = (height - 1) / 1.2
      let share = min(changeFit, room * changeFit / (alone + changeFit))
      let change = min(max(Self.minimum, share), room - Self.minimum)
      changeSize = change
      symbolSize = min(alone, room - change)
    } else {
      symbolSize = alone
      changeSize = nil
    }
  }
}

private struct MarketsHeatTile: View {
  let tile: MarketHeatmapTile
  let frame: CGRect
  let textScale: CGFloat
  let onSelect: () -> Void

  private var change: String { MoneyFormatter.percentPointsSigned(tile.changePct) }

  var body: some View {
    Button(action: onSelect) {
      // A tile, not a card: no radius token is this small.
      // swiftlint:disable:next design_literal_corner_radius
      RoundedRectangle(cornerRadius: 2)
        .fill(MarketsPalette.heat(tile.changePct))
        .overlay { label }
        .frame(width: max(frame.width - 1, 1), height: max(frame.height - 1, 1))
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      Text(verbatim: "\(tile.symbol), \(MoneyFormatter.percentPointsSigned(tile.changePct, fractionDigits: 2))"))
    .position(x: frame.midX, y: frame.midY)
  }

  @ViewBuilder private var label: some View {
    if let fit = HeatTileLabel(symbol: tile.symbol, change: change, size: frame.size, textScale: textScale) {
      // Sized to the tile, which no text style can be.
      // swiftlint:disable design_raw_font_size
      VStack(spacing: 1) {
        Text(verbatim: tile.symbol).font(.system(size: fit.symbolSize, weight: .bold))
        if let changeSize = fit.changeSize {
          Text(verbatim: change).font(.system(size: changeSize, weight: .semibold))
        }
      }
      // swiftlint:enable design_raw_font_size
      .foregroundStyle(.white)
      .lineLimit(1)
      .fixedSize()
    }
  }
}
