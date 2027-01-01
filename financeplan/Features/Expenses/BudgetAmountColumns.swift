import SwiftUI

/// Labelled amounts side by side. An amount never breaks over two lines: when
/// the columns do not fit, as at large text sizes, each becomes a row.
struct BudgetAmountColumns: View {
  struct Item: Identifiable {
    let title: String
    let amount: String
    var color: Color = AppTheme.Colors.foreground

    var id: String { title }
  }

  let items: [Item]

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(items) { item in
          VStack(alignment: .leading, spacing: 4) {
            title(item)
            amount(item)
          }
          .fixedSize()
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      VStack(spacing: 8) {
        ForEach(items) { item in
          HStack(alignment: .firstTextBaseline, spacing: 12) {
            title(item)
            Spacer(minLength: 8)
            amount(item)
              .minimumScaleFactor(0.6)
          }
        }
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func title(_ item: Item) -> some View {
    Text(verbatim: item.title)
      .typography(.caption)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private func amount(_ item: Item) -> some View {
    Text(verbatim: item.amount)
      .typography(.label, weight: .semibold)
      .monospacedDigit()
      .lineLimit(1)
      .foregroundStyle(item.color)
  }
}
