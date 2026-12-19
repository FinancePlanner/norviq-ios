import XCTest

/// Every string Cadence shows has a pt-PT translation. The keys are read
/// from the Cadence sources themselves, so a new string can't slip through.
final class CadenceStringsTests: XCTestCase {
  private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

  /// `Text("…")`, `Label("…")`, `String(localized: "…")` and friends; never
  /// `Text(verbatim:)`, identifiers or previews.
  private static let callPrefixes = [
    "Text(\"", "Label(\"", "Button(\"", "Picker(\"", "String(localized: \"", "LocalizedStringKey(\"",
    "accessibilityLabel(\"", "accessibilityValue(\"", "accessibilityHint(\"", "title: \"", "subtitle: \""
  ]

  /// The source literal with each `\(…)` replaced by `§`.
  static func literals(in source: String) -> [String] {
    var found: [String] = []
    for prefix in callPrefixes {
      var rest = source[...]
      while let start = rest.range(of: prefix) {
        var key = ""
        var index = start.upperBound
        while index < rest.endIndex, rest[index] != "\"" {
          if rest[index] == "\\", rest.index(after: index) < rest.endIndex, rest[rest.index(after: index)] == "(" {
            // Skip a balanced interpolation.
            var depth = 0
            index = rest.index(after: index)
            repeat {
              if rest[index] == "(" { depth += 1 }
              if rest[index] == ")" { depth -= 1 }
              index = rest.index(after: index)
            } while depth > 0 && index < rest.endIndex
            key += "§"
            continue
          }
          key.append(rest[index])
          index = rest.index(after: index)
        }
        if !key.isEmpty { found.append(key) }
        rest = rest[index...]
      }
    }
    return found
  }

  /// A catalog key with its format specifiers as `§` and `%%` as `%`.
  private static let specifiers: NSRegularExpression = {
    // A fixed, valid pattern: a failure here is a typo in this file.
    // swiftlint:disable:next force_try
    try! NSRegularExpression(pattern: "%(\\d+\\$)?(lld|ld|d|@|f|\\.\\d+f)")
  }()

  static func normalized(_ key: String) -> String {
    let range = NSRange(key.startIndex..., in: key)
    return Self.specifiers.stringByReplacingMatches(in: key, range: range, withTemplate: "§")
      .replacingOccurrences(of: "%%", with: "%")
  }

  func testEveryCadenceStringHasPortuguese() throws {
    let catalogURL = repo.appendingPathComponent("financeplan/Localizable.xcstrings")
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    var translated: Set<String> = []
    for (key, entry) in strings {
      let pt = ((entry["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      if pt?["value"] is String { translated.insert(Self.normalized(key)) }
    }

    let folder = repo.appendingPathComponent("financeplan/Features/Cadence")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".swift") && !$0.contains("Preview") }
    var keys: Set<String> = []
    for file in files {
      let source = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
      keys.formUnion(Self.literals(in: source))
    }

    // Guards against a scanner that silently finds nothing.
    XCTAssertGreaterThan(keys.count, 40, "Found only \(keys.count) Cadence strings")
    let missing = keys.filter { !translated.contains($0) }.sorted()
    XCTAssertEqual(missing, [], "Cadence strings without pt-PT")
  }

  func testScannerReadsInterpolationsAndSkipsVerbatim() {
    let source = #"Text("Lower than \(pct)% of \(Int((p * 100).rounded())) years") Text(verbatim: "AMZN")"#
    XCTAssertEqual(Self.literals(in: source), ["Lower than §% of § years"])
    XCTAssertEqual(Self.normalized("Lower than %lld%% of %2$lld years"), "Lower than §% of § years")
  }
}
