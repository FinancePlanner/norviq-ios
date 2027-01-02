import SwiftUI

/// How much of the month's budget is left: a ring beside the three amounts.
struct BudgetUseCard: View {
  let month: BudgetMonthSummary
  let onOpenBudget: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var standing: BudgetStanding { month.standing }
  private var isOver: Bool { standing.state == .overBudget }

  /// The report can be about an earlier month, so it is named.
  private var monthName: String { month.monthStart.formatted(.dateTime.month(.wide)) }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      BudgetSectionHeader(title: "Budget use") { EmptyView() }
      if standing.state == .noBudget {
        VStack(spacing: 0) {
          row(String(localized: "Spent"), standing.spent)
          Divider()
          ReportPrompt(text: "No budget set for \(monthName)", action: "Set budget", onTap: onOpenBudget)
        }
      } else {
        let layout = dynamicTypeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
        layout {
          ring
          VStack(spacing: 0) {
            row(String(localized: "Budget"), standing.budget)
            Divider()
            row(String(localized: "Spent"), standing.spent)
            Divider()
            row(
              isOver ? String(localized: "Over budget") : String(localized: "Left"), abs(standing.left),
              color: isOver ? AppTheme.Colors.loss : AppTheme.Colors.foreground)
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("reports.budgetUse")
  }

  private var ring: some View {
    ZStack {
      Circle().stroke(AppTheme.Colors.tertiaryFill, lineWidth: 12)
      Circle()
        .trim(from: 0, to: Self.ringFraction(standing))
        .stroke(isOver ? AppTheme.Colors.loss : AppTheme.Colors.gain, lineWidth: 12)
        .rotationEffect(.degrees(-90))
      VStack(spacing: 0) {
        Text(verbatim: Self.ringText(standing))
          .typography(.title, weight: .semibold)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.foreground)
        Text(isOver ? "Over budget" : "Left")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .padding(.horizontal, 20)
    }
    .padding(6)
    .frame(width: 128, height: 128)
    .accessibilityElement(children: .combine)
  }

  private func row(_ title: String, _ amount: Double, color: Color = AppTheme.Colors.foreground) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(verbatim: title)
        .typography(.small)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Spacer(minLength: 0)
      Text(verbatim: MoneyFormatter.string(amount, currencyCode: month.currencyCode))
        .typography(.small, weight: .semibold)
        .monospacedDigit()
        .foregroundStyle(color)
        .layoutPriority(1)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .padding(.vertical, 9)
    .accessibilityElement(children: .combine)
  }

  /// What is left, or how far past the budget the month is.
  static func ringPercent(_ standing: BudgetStanding) -> Int {
    let spent = BudgetHero.spentPercent(standing)
    return standing.state == .overBudget ? spent - 100 : 100 - spent
  }

  /// A rest or an overrun too small for a whole percent never reads as none.
  static func ringText(_ standing: BudgetStanding) -> String {
    let percent = ringPercent(standing)
    return percent == 0 && standing.left != 0 ? "<1%" : "\(percent)%"
  }

  /// The ring holds what is left, and is full once nothing is.
  static func ringFraction(_ standing: BudgetStanding) -> Double {
    standing.state == .overBudget ? 1 : Double(ringPercent(standing)) / 100
  }
}

/// One line that says what is missing, with the way to add it on the right.
struct ReportPrompt: View {
  let text: LocalizedStringKey
  let action: LocalizedStringKey
  let onTap: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        message.fixedSize()
        Spacer(minLength: 0)
        button
      }
      VStack(alignment: .leading, spacing: 0) {
        message
        button
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var message: some View {
    Text(text)
      .typography(.small)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private var button: some View {
    Button(action: onTap) {
      Text(action)
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.tint)
        .budgetLinkArea()
    }
    .buttonStyle(.plain)
  }
}
