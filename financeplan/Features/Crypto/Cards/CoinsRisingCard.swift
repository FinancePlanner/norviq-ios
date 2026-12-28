import SwiftUI

/// The share of coins whose price rose over the last day. A count, not a
/// reading of mood, so it carries no fear or greed words and no direction colour.
struct CoinsRisingCard: View {
    /// 0 to 100.
    let share: Int

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                Text("Coins rising today")
                    .typography(.caption, weight: .semibold)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(Double(share) / 100, format: .percent.precision(.fractionLength(0)))
                    .typography(.metricNumber)
                    .foregroundStyle(AppTheme.Colors.foreground)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(AppTheme.Colors.foreground.opacity(0.15))
                        Capsule()
                            .fill(AppTheme.Colors.foreground.opacity(0.6))
                            .frame(width: geo.size.width * CGFloat(share) / 100)
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("crypto.coinsRising")
    }
}
