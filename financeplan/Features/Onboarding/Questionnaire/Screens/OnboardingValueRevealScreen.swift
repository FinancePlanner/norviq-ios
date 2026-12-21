import Charts
import SwiftUI

/// Value reveal: the user's own sample allocation (picked symbols and equal weights)
/// and, when they named any, the spending categories they flagged.
/// No prices, balances or projected outcomes (PRODUCT.md: no promises about returns,
/// no invented figures), and no artificial loading delay.
struct OnboardingValueRevealScreen: View {
  let demoPicks: [String]
  let leakInlinePhrase: String
  let onSavePlan: () -> Void

  @Environment(\.colorScheme) private var colorScheme

  private var pickedTickers: [OnboardingDemoTicker] {
    demoPicks.compactMap { symbol in
      OnboardingDemoTickers.all.first { $0.symbol == symbol }
    }
  }

  // MARK: - Body

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(spacing: 18) {
          headlineBlock
          allocationCard
          if !leakInlinePhrase.isEmpty {
            leakCard
          }
          shareLink
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 24)
      }

      OnboardingActionBar(
        primaryTitle: "Save my starter plan",
        showsArrow: true,
        onPrimary: onSavePlan
      )
    }
  }

  private var headlineBlock: some View {
    VStack(spacing: 8) {
      Text("Here's your starter plan.")
        .typography(.title, weight: .bold)
        .multilineTextAlignment(.center)

      Text("A sample built from what you picked. Your own figures appear once you add your holdings.")
        .typography(.label)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
    }
    .padding(.top, 8)
  }

  // MARK: - Allocation card (donut + legend)

  private var allocationCard: some View {
    GlassCard(cornerRadius: 22) {
      VStack(alignment: .leading, spacing: 14) {
        Text("Wealth")
          .typography(.nano, weight: .semibold)
          .tracking(1.2)
          .foregroundStyle(AppTheme.Colors.bronze(for: colorScheme))

        Text("Your starter portfolio")
          .typography(.caption, weight: .semibold)
          .foregroundStyle(.secondary)

        HStack(alignment: .center, spacing: 18) {
          AllocationDonutChart(tickers: pickedTickers)
            .frame(width: 110, height: 110)

          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(pickedTickers.enumerated()), id: \.element.symbol) { offset, ticker in
              HStack(spacing: 10) {
                Circle()
                  .fill(AllocationDonutChart.color(for: offset, in: colorScheme))
                  .frame(width: 10, height: 10)
                Text(ticker.symbol)
                  .typography(.small, weight: .semibold)
                Spacer()
                Text(OnboardingDemoAllocation.weightLabel(count: pickedTickers.count))
                  .typography(.small)
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      .padding(.vertical, 4)
    }
  }

  // MARK: - Leak callout

  private var leakCard: some View {
    GlassCard(cornerRadius: 22) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Spending")
          .typography(.nano, weight: .semibold)
          .tracking(1.2)
          .foregroundStyle(AppTheme.Colors.bronze(for: colorScheme))

        Text("Where you want to watch")
          .typography(.label, weight: .bold)

        Text("You flagged \(leakInlinePhrase). Norviq tracks these against a monthly budget once you log or import your expenses.")
          .typography(.small)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.vertical, 4)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: - Share

  private var shareLink: some View {
    let summary = shareSummary
    return ShareLink(
      item: ShareURLBuilder.app(),
      subject: Text("My Norviq starter plan"),
      message: Text(summary),
      preview: SharePreview(
        "My Norviq starter plan",
        image: Image(systemName: "chart.pie")
      )
    ) {
      HStack(spacing: 8) {
        Image(systemName: "square.and.arrow.up")
        Text("Share this plan")
          .typography(.small, weight: .semibold)
      }
      .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
      .padding(.vertical, 10)
    }
  }

  /// The picked symbols and their weights; never a price or an outcome.
  private var shareSummary: String {
    OnboardingDemoAllocation.shareText(symbols: pickedTickers.map(\.symbol))
  }
}

// MARK: - Donut chart

private struct AllocationDonutChart: View {
  let tickers: [OnboardingDemoTicker]
  @Environment(\.colorScheme) private var colorScheme

  static func color(for index: Int, in scheme: ColorScheme) -> Color {
    // Brand and neutral tones only. Gain and loss colours mean financial
    // direction (PRODUCT.md), and an equal-weight sample has none.
    let palette: [Color] = [
      AppTheme.Colors.tint(for: scheme),
      AppTheme.Colors.secondaryTint(for: scheme),
      AppTheme.Colors.secondaryText
    ]
    return palette[index % palette.count]
  }

  var body: some View {
    Chart {
      ForEach(Array(tickers.enumerated()), id: \.element.symbol) { offset, ticker in
        SectorMark(
          angle: .value("Weight", 1.0),
          innerRadius: .ratio(0.62),
          angularInset: 2
        )
        .foregroundStyle(Self.color(for: offset, in: colorScheme))
        .annotation(position: .overlay) {
          EmptyView()
        }
        .accessibilityLabel(ticker.symbol)
      }
    }
    .chartLegend(.hidden)
  }
}
