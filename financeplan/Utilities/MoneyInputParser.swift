import Foundation

enum MoneyInputParser {
  /// Reads an amount of money or a quantity the way the person typing it meant
  /// it, or returns nil when the text is not one well-formed number.
  ///
  /// A lone separator is ambiguous on digit count alone: "4,123" is a price
  /// with three decimals to someone on a Portuguese keypad and four thousand
  /// to someone on a US one. The locale settles it — a separator that matches
  /// the locale's decimal mark is a decimal mark, whatever follows it. The other
  /// mark groups only where a thousands group fits: "1.234" is 1234 in Lisbon,
  /// but no one groups "0.125" or "1234.567".
  ///
  /// Everything else is refused rather than guessed at. Dropping what did not
  /// fit used to turn "12,,50" into 1250 and "1e5" into 15.
  static func parse(_ raw: String, locale: Locale = .current) -> Double? {
    read(raw, locale: locale, loneSeparatorIsDecimal: false)?.magnitude
  }

  private static func read(
    _ raw: String,
    locale: Locale,
    loneSeparatorIsDecimal: Bool
  ) -> (isNegative: Bool, magnitude: Double)? {
    guard let (isNegative, body) = unwrapped(raw), let scan = scan(body, locale: locale) else { return nil }

    var marks = scan.marks[...]
    var groups = scan.groups[...]
    var fraction = ""
    if let last = marks.last,
      isDecimal(last, in: scan, locale: locale, loneSeparatorIsDecimal: loneSeparatorIsDecimal) {
      marks.removeLast()
      fraction = groups.removeLast()
    }
    guard marks.isEmpty || isGrouped(groups, by: marks) else { return nil }
    let integer = groups.joined()
    guard let magnitude = Double("\(integer.isEmpty ? "0" : integer).\(fraction.isEmpty ? "0" : fraction)") else { return nil }
    return (isNegative, magnitude)
  }
}

// MARK: - Reading the text

private extension MoneyInputParser {
  /// The digit runs of a number, as ASCII digits, and the marks between them.
  struct Scan {
    var groups = [""]
    var marks: [Character] = []
  }

  static let arabicDecimalMark: Character = "\u{066B}"
  static let arabicGroupingMark: Character = "\u{066C}"

  /// Takes the sign and the currency symbol off. A minus only leads, and the
  /// symbol stands once, at either end.
  static func unwrapped(_ raw: String) -> (isNegative: Bool, body: Substring)? {
    var body = Substring(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    let isNegative = body.first == "-" || body.first == "\u{2212}"
    if isNegative {
      body.removeFirst()
    }
    body = body.drop(while: \.isWhitespace)
    if body.first?.isCurrencySymbol == true {
      body.removeFirst()
    } else if body.last?.isCurrencySymbol == true {
      body.removeLast()
    }
    while body.last?.isWhitespace == true {
      body.removeLast()
    }
    return (isNegative, body.drop(while: \.isWhitespace))
  }

  static func scan(_ body: Substring, locale: Locale) -> Scan? {
    var scan = Scan()
    for character in body {
      if let digit = digit(character) {
        scan.groups[scan.groups.count - 1].append(digit)
      } else if let mark = mark(character, locale: locale) {
        scan.marks.append(mark)
        scan.groups.append("")
      } else {
        return nil
      }
    }
    return scan.groups.allSatisfy(\.isEmpty) ? nil : scan
  }

  /// Any script's decimal digit, as "0"..."9". `isNumber` alone would also let
  /// through "½" and "④".
  static func digit(_ character: Character) -> Character? {
    guard character.unicodeScalars.count == 1,
      character.unicodeScalars.first?.properties.generalCategory == .decimalNumber,
      let value = character.wholeNumberValue else { return nil }
    return Character(String(value))
  }

  /// The separators, with the kinds of space and of apostrophe folded together.
  static func mark(_ character: Character, locale: Locale) -> Character? {
    switch character {
    case ",", ".", arabicDecimalMark, arabicGroupingMark: character
    case "'", "\u{2019}": "'"
    case _ where character.isWhitespace: " "
    case _ where String(character) == locale.groupingSeparator: character
    default: nil
    }
  }

  /// Whether the last separator is the decimal mark; every other one groups.
  static func isDecimal(_ last: Character, in scan: Scan, locale: Locale, loneSeparatorIsDecimal: Bool) -> Bool {
    if last == arabicDecimalMark {
      return true
    }
    guard last == "," || last == "." else { return false }
    // A number has one decimal mark, so "10,000,000" can only be grouping.
    guard scan.marks.filter({ $0 == last }).count == 1 else { return false }
    if scan.marks.count > 1 || loneSeparatorIsDecimal || last == decimalMark(for: locale) {
      return true
    }
    // One separator, used once: the only genuinely ambiguous case.
    return !isGrouped(scan.groups[...], by: scan.marks[...])
  }

  /// "1,234,567" or, as in India, "12,34,567": one kind of mark, 1-3 digits
  /// first, 2-3 in between, exactly 3 last. No group starts a number with zero.
  static func isGrouped(_ groups: ArraySlice<String>, by marks: ArraySlice<Character>) -> Bool {
    guard let first = groups.first, let last = groups.last, Set(marks).count == 1, marks.first != arabicDecimalMark else {
      return false
    }
    return (1...3).contains(first.count) && first.first != "0" && last.count == 3
      && groups.dropFirst().dropLast().allSatisfy { (2...3).contains($0.count) }
  }
}

// MARK: - Signed fields, prefills and typing

extension MoneyInputParser {
  /// `parse`, for fields where a minus means something: `parse` drops it, so a
  /// stored -5 would be read back as 5. Also for forms that refuse a negative
  /// amount, which can only do so if they get to see it.
  static func parseSigned(_ raw: String, locale: Locale = .current) -> Double? {
    read(raw, locale: locale, loneSeparatorIsDecimal: false).map { $0.isNegative ? -$0.magnitude : $0.magnitude }
  }

  /// For exchange rates, percentages and other coefficients, which nobody
  /// groups: a lone separator is the decimal mark, dot or comma, so "1.085" is
  /// 1.085 on a Portuguese phone too. Signed, like `parseSigned`.
  static func parseRate(_ raw: String, locale: Locale = .current) -> Double? {
    read(raw, locale: locale, loneSeparatorIsDecimal: true).map { $0.isNegative ? -$0.magnitude : $0.magnitude }
  }

  /// `parseRate` for the rates kept as `Decimal`.
  static func decimalRate(_ raw: String, locale: Locale = .current) -> Decimal? {
    parseRate(raw, locale: locale).flatMap { Decimal(string: $0.description) }
  }

  /// Reads a field that may be left blank. Blank means "none"; text that cannot
  /// be read is an error, so that it is never saved as "none".
  static func optional<Number>(_ raw: String, read: (String) -> Number?) throws -> Number? {
    if raw.allSatisfy(\.isWhitespace) {
      return nil
    }
    guard let number = read(raw) else { throw UnreadableNumber(text: raw) }
    return number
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
    let marks: Set<Character> = [",", ".", arabicDecimalMark, arabicGroupingMark]
    let text = input.filter { digit($0) != nil || marks.contains($0) }
    guard let last = text.lastIndex(where: marks.contains),
      text[last] == decimalMark(for: locale) || text[last] == arabicDecimalMark else {
      return text
    }
    return String(text[...last]) + text[text.index(after: last)...].prefix(maximumFractionDigits)
  }

  /// "," or ".", whichever a lone separator means here. A locale whose own mark
  /// is another one (Arabic "٫", which `parse` always reads) writes a dot.
  private static func decimalMark(for locale: Locale) -> Character {
    locale.decimalSeparator == "," ? "," : "."
  }
}

/// Something was typed that is not a number. The forms show this instead of
/// saving a 0, a blank or the old value.
struct UnreadableNumber: LocalizedError, Equatable {
  let text: String

  var errorDescription: String? {
    String(localized: "“\(text)” is not a number. Check it and try again.")
  }
}
