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
    modifier(HideKeyboardButtonModifier())
  }
}

private struct HideKeyboardButtonModifier: ViewModifier {
  @State private var isKeyboardShown = false

  func body(content: Content) -> some View {
    content
      .safeAreaPadding(.bottom, floatingButtonHeight)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          HideKeyboardButton()
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
        isKeyboardShown = true
      }
      .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
        isKeyboardShown = false
      }
  }

  /// From iOS 26 the button floats over the page, and a field scrolled to just
  /// above the keys would end up under it. Before that it sits in a bar that
  /// counts as part of the keyboard.
  private var floatingButtonHeight: CGFloat {
    guard #available(iOS 26, *), isKeyboardShown else { return 0 }
    return 60
  }
}
