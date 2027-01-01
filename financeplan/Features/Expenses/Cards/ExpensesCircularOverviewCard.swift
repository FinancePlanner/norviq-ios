import SwiftUI

struct ExpensesCircularOverviewCard: View {
  /// Shown only for a month with a budget.
  let standing: BudgetStanding
  /// The budget's currency; nil prints " —" (see `MoneyFormatter`).
  let currencyCode: String?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var progress: Double = 0

  private var leftAmount: Double { standing.left }
  private var totalAmount: Double { standing.budget }

  private var targetProgress: Double {
    totalAmount > 0 ? max(0, min(1, leftAmount / totalAmount)) : 0
  }

  private var statusColor: Color {
    if leftAmount <= 0 { return AppTheme.Colors.danger }
    if targetProgress <= 0.25 { return AppTheme.Colors.warning }
    return AppTheme.Colors.tint(for: colorScheme)
  }

  var body: some View {
    VStack {
      ZStack {
        Circle()
          .stroke(AppTheme.Colors.tertiaryFill(for: colorScheme), lineWidth: 10)

        Circle()
          .trim(from: 0, to: progress)
          .stroke(statusColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
          .rotationEffect(.degrees(-90))

        VStack(spacing: 8) {
          Text("Monthly Budget")
            .typography(.small)
            .foregroundStyle(.secondary)

          // "Over budget" already says which way, so the amount has no minus.
          Text(verbatim: MoneyFormatter.string(abs(leftAmount), currencyCode: currencyCode))
            .font(.largeTitle.weight(.semibold))
            .monospacedDigit()

          Text(leftAmount < 0 ? "Over budget" : "Remaining")
            .typography(.small, weight: .semibold)
            .foregroundStyle(statusColor)

          Text("\("\(abs(standing.leftPercent ?? 0))%") of \(MoneyFormatter.string(totalAmount, currencyCode: currencyCode))")
            .typography(.small)
            .foregroundStyle(.secondary)
        }
        // Inside the ring the texts shrink; cut off, an amount says nothing.
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .frame(maxWidth: 184)
      }
      .aspectRatio(1, contentMode: .fit)
      .frame(maxHeight: 220)
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .accessibilityElement(children: .combine)
    .onAppear(perform: updateProgress)
    .onChange(of: targetProgress) { _, _ in updateProgress() }
  }

  private func updateProgress() {
    guard !reduceMotion else {
      progress = targetProgress
      return
    }
    withAnimation(AppMotion.dataReveal) { progress = targetProgress }
  }
}
