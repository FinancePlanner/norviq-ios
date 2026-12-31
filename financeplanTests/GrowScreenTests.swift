import XCTest
@testable import financeplan

@MainActor
final class GrowScreenTests: XCTestCase {
  private let unitedStates = Locale(identifier: "en_US")
  private let portugal = Locale(identifier: "pt_PT")
  private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

  /// An English app on a phone set to Portugal: the figure follows the app,
  /// what is typed follows the keypad.
  func testFieldReadsLikeTheScreenAndEditsLikeTheKeypad() {
    XCTAssertEqual(
      WholeMoneyField.text(for: 1400, currencyCode: "USD", isEditing: false, keypadLocale: portugal, locale: unitedStates),
      "$1,400")
    let editing = WholeMoneyField.text(
      for: 1400.5, currencyCode: "USD", isEditing: true, keypadLocale: portugal, locale: unitedStates)
    XCTAssertEqual(editing, "1400,5")
    XCTAssertEqual(WholeMoneyField.amount(from: editing, previous: 0, keypadLocale: portugal), 1400.5)
  }

  func testAClearedFieldIsZeroAndAnUnfinishedOneKeepsItsAmount() {
    XCTAssertEqual(WholeMoneyField.amount(from: "", previous: 400, keypadLocale: portugal), 0)
    XCTAssertEqual(WholeMoneyField.amount(from: "4,,", previous: 400, keypadLocale: portugal), 400)
  }

  func testEveryGrowStringAndEyebrowHasPortuguese() throws {
    let catalogURL = repo.appendingPathComponent("financeplan/Localizable.xcstrings")
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let translated = Set(strings.filter { ($0.value["localizations"] as? [String: Any])?["pt-PT"] != nil }
      .keys.map(CadenceStringsTests.normalized))

    let grow = try String(
      contentsOf: repo.appendingPathComponent("financeplan/Features/Planning/GrowScreen.swift"), encoding: .utf8)
    let watch = try String(
      contentsOf: repo.appendingPathComponent("financeplan/Components/VigilWatch.swift"), encoding: .utf8)
    // The scanner does not know these helpers of the screen.
    var helpers = grow
    for helper in ["metric(\"", "legendItem(\"", "currencyField(\"", "slider(\"", "LabeledContent(\"", "Toggle(\""] {
      helpers = helpers.replacingOccurrences(of: helper, with: "Text(\"")
    }
    let keys = Set(CadenceStringsTests.literals(in: helpers) + CadenceStringsTests.literals(in: watch))
    XCTAssertGreaterThan(keys.count, 30, "Found only \(keys.count) strings")
    XCTAssertEqual(keys.subtracting(translated).sorted(), [], "Strings without pt-PT")
    XCTAssertFalse(keys.contains("Spending · DCA"))
  }
}
