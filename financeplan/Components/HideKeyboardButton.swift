import Factory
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

/// The button is part of the page, so the page leaves room for it. A
/// `.keyboard` toolbar does not: from iOS 26 it floats over the field above the
/// keys. Room left for it by hand was short on iOS 27 from the third time the
/// keyboard opened.
private struct HideKeyboardButtonModifier: ViewModifier {
  @InjectedObservable(\.quickAssistantCoordinator) private var quickAssistant
  @State private var isKeyboardShown = false

  func body(content: Content) -> some View {
    content
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if isKeyboardShown {
          HideKeyboardButton()
            .buttonStyle(PressableStyle())
            .appGlassEffect(.circle)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
        // Not for the Ask Q card: it lies over the page and has its own field.
        isKeyboardShown = !quickAssistant.isPresented
      }
      .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
        isKeyboardShown = false
      }
  }
}
