import StockPlanShared
import SwiftUI

/// The market's mood on a straight scale. One ink throughout: gain and loss
/// colours mean direction and gold means emphasis, and this is neither. The
/// band is always written out.
struct MarketMoodCard: View {
  let mood: MarketMoodModel
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var showsInputs = false

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Market mood")
              .typography(.small, weight: .semibold)
              .accessibilityAddTraits(.isHeader)
            if let day = MarketMoodModel.dayLabel(mood.asOf, locale: locale) {
              Text("Close of \(day)")
                .typography(.caption)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            }
          }
          Spacer(minLength: 0)
          MarketShareButton(card: .mood, title: "Market mood")
        }
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
          Text(verbatim: "\(mood.score)").typography(.metricNumber)
          Text(LocalizedStringKey(mood.band)).typography(.headline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("marketMood.reading")

        MarketMoodScale(score: mood.score, segment: mood.segment)

        if !mood.comparisons.isEmpty { comparisons }
        if !mood.inputs.isEmpty { inputs }

        Text("Describes the market today. It does not predict it. Not financial advice.")
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(AppTheme.Colors.foreground)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("marketMood.card")
  }

  private var comparisons: some View {
    let column = GridItem(.flexible(), alignment: .topLeading)
    return LazyVGrid(
      columns: dynamicTypeSize.isAccessibilitySize ? [column] : [column, column],
      alignment: .leading,
      spacing: AppTheme.Spacing.md
    ) {
      ForEach(mood.comparisons, id: \.label) { item in
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
          Text(LocalizedStringKey(item.label))
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
          HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xs) {
            Text(verbatim: "\(item.score)").typography(.small, weight: .semibold).monospacedDigit()
            Text(LocalizedStringKey(item.band)).typography(.small)
          }
        }
        .accessibilityElement(children: .combine)
      }
    }
  }

  private var inputs: some View {
    DisclosureGroup(isExpanded: $showsInputs) {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        ForEach(mood.inputs, id: \.label) { item in
          HStack(alignment: .firstTextBaseline) {
            Text(LocalizedStringKey(item.label))
              .typography(.small)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AppTheme.Spacing.sm)
            Text(verbatim: "\(item.score)").typography(.small, weight: .semibold).monospacedDigit()
          }
          .accessibilityElement(children: .combine)
        }
        Text("Each input runs from 0, fear, to 100, greed, against its own last three years.")
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.top, AppTheme.Spacing.sm)
    } label: {
      Text("What goes into it").typography(.small, weight: .semibold)
        .multilineTextAlignment(.leading)
    }
    .tint(AppTheme.Colors.foreground)
    .accessibilityIdentifier("marketMood.inputs")
  }
}

/// 0 to 100 in five segments, with a dot on the score. VoiceOver skips it: the
/// score and band are read out above.
struct MarketMoodScale: View {
  let score: Int
  let segment: Int
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private static let edges = MarketMoodModel.bandEdges
  private let dot: CGFloat = 12
  private let bar: CGFloat = 4

  var body: some View {
    VStack(spacing: AppTheme.Spacing.xs) {
      GeometryReader { geo in
        let width = geo.size.width
        ForEach(0..<Self.edges.count - 1, id: \.self) { index in
          let start = width * CGFloat(Self.edges[index]) / 100
          let end = width * CGFloat(Self.edges[index + 1]) / 100
          Capsule()
            .fill(AppTheme.Colors.foreground.opacity(index == segment ? 0.45 : 0.15))
            .frame(width: max(0, end - start - 2), height: bar)
            .position(x: (start + end) / 2, y: dot / 2)
        }
        Circle()
          .fill(AppTheme.Colors.foreground)
          .frame(width: dot, height: dot)
          .position(x: min(max(width * CGFloat(score) / 100, dot / 2), width - dot / 2), y: dot / 2)
      }
      .frame(height: dot)

      // At accessibility sizes 45 and 55 would run into each other.
      if !dynamicTypeSize.isAccessibilitySize { labels }
    }
    .accessibilityHidden(true)
  }

  private var labels: some View {
    label(0)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(alignment: .trailing) { label(100) }
      .overlay {
        GeometryReader { geo in
          ForEach(Self.edges.dropFirst().dropLast(), id: \.self) { edge in
            label(edge).position(x: geo.size.width * CGFloat(edge) / 100, y: geo.size.height / 2)
          }
        }
      }
  }

  private func label(_ edge: Int) -> some View {
    Text(verbatim: "\(edge)")
      .typography(.nano)
      .monospacedDigit()
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .fixedSize()
  }
}

/// One line for Cadence, opening Wealth's Markets segment.
struct MarketMoodLine: View {
  let mood: MarketMoodModel
  @Environment(\.locale) private var locale
  @Environment(WealthNavigation.self) private var wealth: WealthNavigation?

  var body: some View {
    Button {
      wealth?.show(.markets)
    } label: {
      HStack(spacing: AppTheme.Spacing.sm) {
        // Stacks when the text is too large, or the language too long, for one line.
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
            title.lineLimit(1)
            reading.lineLimit(1)
            Spacer(minLength: 0)
            day.lineLimit(1)
          }
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            title
            reading
            day
          }
          .multilineTextAlignment(.leading)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right")
          .imageScale(.small)
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      .typography(.small)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .accessibilityElement(children: .combine)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("cadence.marketMood")
  }

  private var title: some View {
    Text("Market mood").foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private var reading: some View {
    HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xs) {
      Text(verbatim: "\(mood.score)")
      Text(LocalizedStringKey(mood.band))
    }
    .foregroundStyle(AppTheme.Colors.foreground)
  }

  @ViewBuilder private var day: some View {
    if let day = MarketMoodModel.dayLabel(mood.asOf, locale: locale) {
      Text("Close of \(day)")
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
    }
  }
}

#if DEBUG
#Preview("Market mood") {
  if let mood = MarketMoodModel(
    MarketMoodResponse(
      status: "ready", score: 62, band: .greed, asOf: "2026-12-24",
      comparisons: [
        .init(period: "previous_close", score: 54, band: .neutral), .init(period: "week", score: 21, band: .extremeFear),
        .init(period: "month", score: 7, band: .extremeFear), .init(period: "year", score: 70, band: .greed)
      ],
      inputs: [.init(key: "trend", score: 12), .init(key: "volatility", score: 99)]
    )
  ) {
    MarketMoodCard(mood: mood).padding()
  }
}
#endif
