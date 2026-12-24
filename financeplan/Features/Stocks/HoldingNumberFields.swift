import Foundation

/// The quantity and price fields of an edit form for something already held.
/// Prefill and reading live together because they only work as a pair.
struct HoldingNumberFields: Equatable {
  var quantity: String
  var price: String

  init(quantity: Double, price: Double, locale: Locale = .current) {
    self.quantity = MoneyInputParser.text(for: quantity, locale: locale)
    self.price = MoneyInputParser.text(for: price, locale: locale)
  }

  func parsed(locale: Locale = .current) -> (quantity: Double, price: Double)? {
    guard let quantity = MoneyInputParser.parse(quantity, locale: locale),
      let price = MoneyInputParser.parse(price, locale: locale) else { return nil }
    return (quantity, price)
  }
}
