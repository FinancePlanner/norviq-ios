import SwiftUI

/// Hides the keyboard. The number pad has no key that does it.
struct HideKeyboardButton: View {
  var body: some View {
    Button(action: hideKeyboard) {
      Image(systemName: "keyboard.chevron.compact.down")
        .font(.title3)
        .foregroundStyle(AppTheme.Colors.tint)
        // An icon: at the largest sizes the width goes to the label beside it.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .accessibilityLabel(Text("Hide keyboard"))
    .accessibilityIdentifier("form.hideKeyboardButton")
  }

  private func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
  }
}

extension View {
  /// Puts `HideKeyboardButton` above the keyboard, for screens with number
  /// fields. Attach it once to a screen, or to the content of a sheet: a second
  /// one on the same screen shows a second button. Forms with a
  /// `FormActionBar` already have the button there.
  func hideKeyboardButton() -> some View {
    toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        HideKeyboardButton()
      }
    }
  }
}
