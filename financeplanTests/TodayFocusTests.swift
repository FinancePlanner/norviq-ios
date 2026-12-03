import Foundation
import XCTest
@testable import financeplan

/// The Today focus rules, proven against the golden fixture that web runs too.
/// `Fixtures/focus.json` is a byte-for-byte copy of
/// `docs/design-system-fixtures/focus.json`; never edit it here.
@MainActor
final class TodayFocusTests: XCTestCase {
  private struct Fixtures: Decodable {
    let version: String
    let cases: [Case]
  }

  private struct Case: Decodable {
    let name: String
    let today: String
    let input: FocusInput
    let dismissed: [String]
    let expected: [FocusItem]
  }

  private func loadFixtures() throws -> Fixtures {
    let bundle = Bundle(for: TodayFocusTests.self)
    let url = try XCTUnwrap(
      bundle.url(forResource: "focus", withExtension: "json")
        ?? bundle.url(forResource: "focus", withExtension: "json", subdirectory: "Fixtures"),
      "Fixtures/focus.json is missing from the test bundle"
    )
    return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
  }

  func testFixtureCases() throws {
    let fixtures = try loadFixtures()
    XCTAssertEqual(fixtures.cases.count, 15)
    for c in fixtures.cases {
      XCTAssertEqual(
        TodayFocus.items(c.input, today: c.today, dismissed: Set(c.dismissed)), c.expected, c.name)
    }
  }

  private func makeDefaults() throws -> (UserDefaults, String) {
    let suite = "TodayFocusTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    return (defaults, suite)
  }

  func testDismissalKeepsNewest50() throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = FocusDismissalStore(defaults: defaults)
    let keys = (0..<60).map { "key-\($0)" }
    for key in keys { store.dismiss(key) }
    let kept = store.dismissed()
    XCTAssertEqual(kept.count, 50)
    for key in keys.prefix(10) { XCTAssertFalse(kept.contains(key), key) }
    for key in keys.suffix(50) { XCTAssertTrue(kept.contains(key), key) }
  }

  func testDismissalSurvivesCorruptValue() throws {
    let (defaults, suite) = try makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("{", forKey: "norviq.focus.dismissed")
    let store = FocusDismissalStore(defaults: defaults)
    XCTAssertTrue(store.dismissed().isEmpty)
    store.dismiss("a")
    XCTAssertEqual(store.dismissed(), ["a"])
  }
}
