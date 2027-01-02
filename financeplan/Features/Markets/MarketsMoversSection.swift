import SwiftUI

/// Title, detail and share button in one row. Where that would break the title
/// (long translations, large text), the detail goes below.
struct MarketsSectionHeader<Detail: View>: View {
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
    Text(title)
      .font(.headline)
      .foregroundStyle(AppTheme.Colors.foreground)
      .accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder private var shareButton: some View {
    if let share {
      MarketShareButton(card: share, title: title)
    }
  }
}

struct MarketsMoversSection: View {
  let gainers: [MarketMover]
  let losers: [MarketMover]
  let canShare: Bool
  @State private var showingGainers = true

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      MarketsSectionHeader(title: "Movers", share: canShare ? .movers : nil) {
        Picker("Movers", selection: $showingGainers) {
          Text("Gainers").tag(true)
          Text("Losers").tag(false)
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
      }

      VStack(spacing: 0) {
        let shown = Array((showingGainers ? gainers : losers).prefix(8))
        ForEach(shown) { mover in
          if mover.id != shown.first?.id { Divider() }
          MarketsMoverRow(mover: mover)
        }
      }

      if canShare {
        Text("The shared image shows the biggest moves among the 150 largest US companies.")
          .font(.caption2)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct MarketsMoverRow: View {
  let mover: MarketMover
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .subheadline) private var symbolWidth: CGFloat = 64

  var body: some View {
    let isLarge = dynamicTypeSize.isAccessibilitySize
    let row = isLarge
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppTheme.Spacing.xs))
      : AnyLayout(HStackLayout(spacing: AppTheme.Spacing.sm))
    row {
      Text(verbatim: mover.symbol)
        .font(.subheadline.weight(.bold).monospaced())
        .foregroundStyle(AppTheme.Colors.foreground)
        .lineLimit(1)
        .frame(minWidth: symbolWidth, alignment: .leading)
      Text(verbatim: mover.name)
        .font(.subheadline)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .lineLimit(isLarge ? 2 : 1)
      if !isLarge { Spacer(minLength: 0) }
      VStack(alignment: isLarge ? .leading : .trailing, spacing: 1) {
        Text(mover.price, format: .number.precision(.fractionLength(2)))
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(AppTheme.Colors.foreground)
        Text(verbatim: MoneyFormatter.percentPointsSigned(mover.changePct, fractionDigits: 2))
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(MarketsPalette.change(mover.changePct))
      }
      // The price never gives way to a long name.
      .fixedSize()
    }
    .padding(.vertical, AppTheme.Spacing.xs)
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}
