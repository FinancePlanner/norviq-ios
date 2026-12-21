import SwiftUI

/// Full-width selectable row used by single-select (goal) and multi-select (pain points) screens.
/// Visual: title + selection indicator (check or radio). Text only: the voice is literal, no emoji.
struct OnboardingSelectableRow: View {
  let title: String
  let isSelected: Bool
  let isMultiSelect: Bool
  let action: () -> Void

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Button(action: action) {
      HStack(spacing: 14) {
        Text(title)
          .typography(.label, weight: .medium)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)

        selectionIndicator
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .appCardSurface(cornerRadius: AppTheme.Radius.card)
      .overlay {
        RoundedRectangle(cornerRadius: 16)
          .stroke(
            isSelected ? AppTheme.Colors.tint(for: colorScheme) : .clear,
            lineWidth: 2
          )
      }
    }
    .buttonStyle(PressableStyle())
  }

  @ViewBuilder
  private var selectionIndicator: some View {
    if isMultiSelect {
      Image(systemName: isSelected ? "checkmark.square.fill" : "square")
        .font(.title3)
        .foregroundStyle(isSelected ? AppTheme.Colors.tint(for: colorScheme) : .secondary)
    } else {
      Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
        .font(.title3)
        .foregroundStyle(isSelected ? AppTheme.Colors.tint(for: colorScheme) : .secondary)
    }
  }
}
