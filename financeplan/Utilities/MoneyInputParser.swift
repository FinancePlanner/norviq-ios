import Foundation

enum MoneyInputParser {
  /// Reads a number the way the person typing it meant it.
  ///
  /// A lone separator is ambiguous on digit count alone: "4,123" is a price
  /// with three decimals to someone on a Portuguese keypad and four thousand
  /// to someone on a US one. The locale settles it — a separator that matches
  /// the locale's decimal mark is a decimal mark, whatever follows it.
  static func parse(_ raw: String, locale: Locale = .current) -> Double? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    let filtered = trimmed.filter { $0.isNumber || $0 == "," || $0 == "." }
    guard !filtered.isEmpty else { return nil }
    guard filtered.contains(where: \.isNumber) else { return nil }

    let characters = Array(filtered)
    let separatorIndexes = characters.indices.filter { characters[$0] == "," || characters[$0] == "." }

    if separatorIndexes.isEmpty {
      return Double(filtered)
    }

    let decimalMark = decimalMark(for: locale)
    let groupingMark = locale.groupingSeparator.flatMap(\.first)
    let distinctSeparators = Set(separatorIndexes.map { characters[$0] })

    // One separator, used once: the only genuinely ambiguous case.
    if distinctSeparators.count == 1, separatorIndexes.count == 1 {
      let separator = characters[separatorIndexes[0]]
      let leadingDigits = separatorIndexes[0]
      let trailingDigits = characters.count - separatorIndexes[0] - 1

      let isGrouping: Bool = if separator == decimalMark {
        false // The locale's own decimal mark is never grouping.
      } else if separator == groupingMark {
        leadingDigits > 0 && trailingDigits == 3
      } else {
        leadingDigits > 0 && trailingDigits == 3
      }

      if isGrouping {
        return Double(characters.filter(\.isNumber).map(String.init).joined())
      }
      return decimalValue(characters, decimalIndex: separatorIndexes[0])
    }

    // The same separator more than once ("10,000,000"): a number has one
    // decimal mark, so these can only be grouping.
    if distinctSeparators.count == 1 {
      return Double(characters.filter(\.isNumber).map(String.init).joined())
    }

    // Both separators: the last one is the decimal mark, the rest group.
    return decimalValue(characters, decimalIndex: separatorIndexes.last!)
  }

  private static func decimalValue(_ characters: [Character], decimalIndex: Int) -> Double? {
    var normalized = ""
    for (index, character) in characters.enumerated() {
      if character.isNumber {
        normalized.append(character)
      } else if index == decimalIndex {
        normalized.append(".")
      }
    }
    guard normalized != ".", !normalized.isEmpty else { return nil }
    return Double(normalized)
  }
}

// MARK: - Signed fields, prefills and typing

extension MoneyInputParser {
  /// `parse`, for fields where a minus means something: `parse` drops it, so a
  /// stored -5 would be read back as 5. Also for forms that refuse a negative
  /// amount, which can only do so if they get to see it.
  static func parseSigned(_ raw: String, locale: Locale = .current) -> Double? {
    guard let magnitude = parse(raw, locale: locale) else { return nil }
    let sign = raw.trimmingCharacters(in: .whitespacesAndNewlines).first
    return sign == "-" || sign == "\u{2212}" ? -magnitude : magnitude
  }

  /// The text to prefill a number field with: exactly what `parse` reads back
  /// as `value` in the same locale.
  ///
  /// `String(value)` always writes a dot, which a Portuguese phone reads as
  /// grouping ("0.125" becomes 125), and turns 0.00000001 into "1e-08".
  /// `.formatted()` rounds. This writes every digit the number has, with the
  /// locale's decimal mark, no grouping and no exponent.
  static func text(for value: Double, locale: Locale = .current) -> String {
    guard value.isFinite else { return "" }
    let mark = String(decimalMark(for: locale))
    // `description` is the shortest text that reads back as the same Double.
    let parts = value.magnitude.description.split(separator: "e", maxSplits: 1)
    let mantissa = parts[0].split(separator: ".", maxSplits: 1)
    let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
    var digits = mantissa.joined()
    var pointIndex = mantissa[0].count + exponent
    if pointIndex < 1 {
      digits = String(repeating: "0", count: 1 - pointIndex) + digits
      pointIndex = 1
    }
    digits += String(repeating: "0", count: max(0, pointIndex - digits.count))

    var fraction = digits.dropFirst(pointIndex)
    while fraction.last == "0" {
      fraction.removeLast()
    }
    let sign = value < 0 ? "-" : ""
    return sign + digits.prefix(pointIndex) + (fraction.isEmpty ? "" : mark + fraction)
  }

  /// `parseSigned` for the amounts kept as `Decimal`. Through text, because
  /// `Decimal(250.1)` carries the Double's binary error.
  static func decimal(_ raw: String, locale: Locale = .current) -> Decimal? {
    parseSigned(raw, locale: locale).flatMap { Decimal(string: $0.description) }
  }

  /// `text(for:)` for a `Decimal`, whose own text never has an exponent.
  static func text(forDecimal value: Decimal, locale: Locale = .current) -> String {
    NSDecimalNumber(decimal: value).stringValue
      .replacingOccurrences(of: ".", with: String(decimalMark(for: locale)))
  }

  /// Cleans an amount as it is typed: digits and separators only, and at most
  /// `maximumFractionDigits` after the decimal mark. Separators are left as
  /// typed, because which one is the decimal mark is `parse`'s call.
  static func filtered(_ input: String, maximumFractionDigits: Int = 2, locale: Locale = .current) -> String {
    let text = input.filter { $0.isNumber || $0 == "," || $0 == "." }
    guard let last = text.lastIndex(where: { $0 == "," || $0 == "." }), text[last] == decimalMark(for: locale) else {
      return text
    }
    return String(text[...last]) + text[text.index(after: last)...].prefix(maximumFractionDigits)
  }

  /// "," or ".", the two marks `parse` understands. A locale with another mark
  /// (Arabic "٫") reads and writes a dot.
  private static func decimalMark(for locale: Locale) -> Character {
    locale.decimalSeparator == "," ? "," : "."
  }
}
