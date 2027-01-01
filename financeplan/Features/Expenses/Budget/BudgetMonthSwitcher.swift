import SwiftUI

/// The month shown on Budget, with an arrow to the one before and after.
struct BudgetMonthSwitcher: View {
  @Binding var selectedMonth: Date
  /// Nil at either end, which turns that arrow off.
  let earlierMonth: Date?
  let laterMonth: Date?

  var body: some View {
    HStack(spacing: 0) {
      arrow("chevron.left", "Previous month", to: earlierMonth)
      Text(selectedMonth, format: .dateTime.month(.wide).year())
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.foreground)
        .multilineTextAlignment(.center)
        .frame(minWidth: 128)
      arrow("chevron.right", "Next month", to: laterMonth)
      Spacer(minLength: 0)
    }
  }

  private func arrow(_ symbol: String, _ label: LocalizedStringKey, to month: Date?) -> some View {
    Button {
      if let month { selectedMonth = month }
    } label: {
      Image(systemName: symbol)
        .typography(.small, weight: .semibold)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
        .foregroundStyle(month == nil ? AppTheme.Colors.tertiaryText : AppTheme.Colors.tint)
    }
    .buttonStyle(.plain)
    .disabled(month == nil)
    .accessibilityLabel(Text(label))
  }
}
