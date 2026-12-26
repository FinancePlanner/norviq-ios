import Foundation

/// The amount field of a plan item. It remembers what it was prefilled with, so
/// that a form saved with the amount untouched sends the stored amount, which
/// can have more decimals than anyone types, and a typed one is sent exactly.
struct PlanItemAmountInput: Equatable {
  var text: String
  private let prefill: String
  private let stored: Double?

  /// A new item: blank until something is typed.
  init() {
    text = ""
    prefill = ""
    stored = nil
  }

  init(stored: Double, locale: Locale = .current) {
    prefill = stored.formatted(.number.precision(.fractionLength(0...15)).grouping(.never).locale(locale))
    text = prefill
    self.stored = stored
  }

  /// The amount to save, or nil when the field is blank or cannot be read.
  func amount(locale: Locale = .current) -> Double? {
    if let stored, text == prefill {
      return stored
    }
    // `parse` drops a minus, and an amount here is never negative.
    guard !text.contains(where: { $0 == "-" || $0 == "\u{2212}" }) else { return nil }
    return MoneyInputParser.parse(text, locale: locale)
  }

  static var problem: String {
    String(localized: "Enter a valid amount, like 2500 or 2500.50.")
  }
}
