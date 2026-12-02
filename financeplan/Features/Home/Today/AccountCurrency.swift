import Foundation

/// The currency of the Today total, from each portfolio's `baseCurrency`.
/// Never from the unscoped performance `baseCurrency`, which is always "USD".
nonisolated struct AccountCurrency: Equatable, Sendable {
  let code: String?
  let mixed: Bool

  /// Mirrors web account-currency.ts: trims and upper-cases; only /^[A-Z]{3}$/ codes count.
  static func from(_ baseCurrencies: [String?]) -> AccountCurrency {
    var codes: Set<String> = []
    for raw in baseCurrencies {
      let code = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      if code.count == 3, code.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) {
        codes.insert(code)
      }
    }
    if codes.count > 1 { return AccountCurrency(code: nil, mixed: true) }
    return AccountCurrency(code: codes.first, mixed: false)
  }
}
