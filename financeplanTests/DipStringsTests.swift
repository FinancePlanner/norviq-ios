import XCTest

/// Every text of the Dip Finder has a pt-PT translation. Its model keeps texts
/// in tuples and ternaries, where the scanner of `CadenceStringsTests` doesn't
/// look, so this one takes every string literal and leaves out what isn't text.
final class DipStringsTests: XCTestCase {
  private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

  /// Names and glue: never shown, or the same in every language.
  private static let notTexts: Set<String> = [
    "", ", ", "§", "Dip Finder", "chart.line.downtrend.xyaxis", "cadence.dipFinder",
    "dips.screen", "dips.empty", "dips.error", "dips.retry", "dips.openHoldings", "dips.reference",
    "dips.summary", "dips.waiting", "dips.row.§"
  ]

  /// Each literal with its interpolations as `§`. Comments and the English of
  /// a key (`defaultValue:`) are skipped.
  static func literals(in source: String) -> Set<String> {
    var found: Set<String> = []
    for line in source.split(separator: "\n") where !line.drop(while: \.isWhitespace).hasPrefix("//") {
      var rest = line[...]
      while let open = rest.firstIndex(of: "\"") {
        let isDefault = rest[..<open].hasSuffix("defaultValue: ")
        var text = ""
        var index = rest.index(after: open)
        while index < rest.endIndex, rest[index] != "\"" {
          if rest[index...].hasPrefix("\\(") {
            var depth = 0
            index = rest.index(after: index)
            repeat {
              if rest[index] == "(" { depth += 1 }
              if rest[index] == ")" { depth -= 1 }
              index = rest.index(after: index)
            } while depth > 0 && index < rest.endIndex
            text += "§"
          } else {
            text.append(rest[index])
            index = rest.index(after: index)
          }
        }
        if !isDefault { found.insert(text) }
        rest = index < rest.endIndex ? rest[rest.index(after: index)...] : ""
      }
    }
    return found
  }

  func testEveryTextHasPortuguese() throws {
    let catalogURL = repo.appendingPathComponent("financeplan/Localizable.xcstrings")
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    var translated: Set<String> = []
    for (key, entry) in strings {
      let pt = ((entry["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      if pt?["value"] is String { translated.insert(CadenceStringsTests.normalized(key)) }
    }

    let folder = repo.appendingPathComponent("financeplan/Features/Dips")
    var texts: Set<String> = []
    for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
      texts.formUnion(
        Self.literals(in: try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)))
    }
    texts.subtract(Self.notTexts)

    // Guards against a scanner that silently finds nothing.
    XCTAssertGreaterThan(texts.count, 55, "Found only \(texts.count) texts")
    XCTAssertEqual(texts.subtracting(translated).sorted(), [], "Dip Finder texts without pt-PT")
  }

  func testScannerReadsTuplesAndSkipsDefaults() {
    let source = #"""
      // "a comment"
      ("1 of \(total) fell", "\(below) of \(total) fell")
      LocalizedStringResource("dips.spoken.up", defaultValue: "up \(size)")
      """#
    XCTAssertEqual(Self.literals(in: source), ["1 of § fell", "§ of § fell", "dips.spoken.up"])
  }
}
