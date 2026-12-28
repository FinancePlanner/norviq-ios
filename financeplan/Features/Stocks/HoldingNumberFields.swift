import Foundation

/// The quantity and price fields of an edit form for something already held.
/// Prefill and reading live together because they only work as a pair.
struct HoldingNumberFields: Equatable {
  var quantity: String
  var price: String

  init(quantity: String, price: String) {
    self.quantity = quantity
    self.price = price
  }

  init(quantity: Double, price: Double, locale: Locale = .current) {
    self.quantity = MoneyInputParser.text(for: quantity, locale: locale)
    self.price = MoneyInputParser.text(for: price, locale: locale)
  }

  /// Signed, so that a stored negative number keeps its minus.
  func parsed(locale: Locale = .current) -> (quantity: Double, price: Double)? {
    guard let quantity = MoneyInputParser.parseSigned(quantity, locale: locale),
      let price = MoneyInputParser.parseSigned(price, locale: locale) else { return nil }
    return (quantity, price)
  }

  /// For a new holding. The server adds it to one already held, so a negative
  /// quantity would take some away. The price can be 0: an airdrop or a gift.
  func parsedAsNew(locale: Locale = .current) -> (quantity: Double, price: Double)? {
    parsed(locale: locale).flatMap { $0.quantity > 0 && $0.price >= 0 ? $0 : nil }
  }
}
