import SwiftUI

/// A plain heading with one action on the right, as on the rest of Budget.
struct BudgetSectionHeader<Action: View>: View {
  let title: LocalizedStringKey
  @ViewBuilder let action: Action

  var body: some View {
    HStack(spacing: 12) {
      Text(title)
        .typography(.body, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.foreground)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      action
        .buttonStyle(.plain)
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.tint)
    }
    .frame(minHeight: 44)
  }
}

extension View {
  /// The whole height of a header's link can be tapped.
  func budgetLinkArea() -> some View {
    frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect)
  }
}
