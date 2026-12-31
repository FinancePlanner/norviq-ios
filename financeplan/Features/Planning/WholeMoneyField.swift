import SwiftUI

/// An amount without cents that recalculates as it is typed. At rest it reads
/// like every other amount on the screen ("$400", "400 US$"); while it is
/// edited it is a plain number in the keypad's own format.
///
/// `TextField(value:format:)` prints in the phone's region, not in the app's
/// language, which is how "US$400" ended up beside "$400,318".
struct WholeMoneyField: View {
  let label: LocalizedStringKey
  @Binding var value: Double
  let currencyCode: String?

  @State private var text = ""
  @FocusState private var isFocused: Bool

  var body: some View {
    TextField(label, text: $text)
      .keyboardType(.decimalPad)
      .multilineTextAlignment(.trailing)
      .typography(.numeric)
      .focused($isFocused)
      .onAppear(perform: showValue)
      .onChange(of: isFocused) { _, _ in showValue() }
      .onChange(of: currencyCode) { _, _ in showValue() }
      .onChange(of: value) { _, _ in
        // Not while typing: "12," would lose its comma.
        if !isFocused { showValue() }
      }
      .onChange(of: text) { _, newText in
        guard isFocused else { return }
        text = MoneyInputParser.filtered(newText)
        value = Self.amount(from: text, previous: value)
      }
  }

  private func showValue() {
    text = Self.text(for: value, currencyCode: currencyCode, isEditing: isFocused)
  }

  static func text(
    for value: Double,
    currencyCode: String?,
    isEditing: Bool,
    keypadLocale: Locale = .current,
    locale: Locale = MoneyFormatter.defaultLocale
  ) -> String {
    isEditing
      ? MoneyInputParser.text(for: value, locale: keypadLocale)
      : MoneyFormatter.whole(value, currencyCode: currencyCode, locale: locale)
  }

  /// A cleared field is zero; text that is not a number yet keeps the last one.
  static func amount(from text: String, previous: Double, keypadLocale: Locale = .current) -> Double {
    text.isEmpty ? 0 : MoneyInputParser.parse(text, locale: keypadLocale) ?? previous
  }
}
