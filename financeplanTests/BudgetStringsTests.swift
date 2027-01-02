import XCTest

/// Every text on the Budget screen has a pt-PT translation. The keys are read
/// from the sources, as in `CadenceStringsTests`.
final class BudgetStringsTests: XCTestCase {
  private let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("financeplan")

  func testEveryBudgetStringHasPortuguese() throws {
    let catalog = try XCTUnwrap(
      JSONSerialization.jsonObject(
        with: Data(contentsOf: app.appendingPathComponent("Localizable.xcstrings"))) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let translated = Set(strings.compactMap { key, entry -> String? in
      let portuguese = (entry["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any]
      guard portuguese?["stringUnit"] != nil || portuguese?["variations"] != nil else { return nil }
      return CadenceStringsTests.normalized(key)
    })

    let expenses = app.appendingPathComponent("Features/Expenses")
    let budget = expenses.appendingPathComponent("Budget")
    let reports = app.appendingPathComponent("Features/Reports/Spending")
    let files = try [budget, reports].flatMap {
      try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
    }
    .filter { $0.pathExtension == "swift" } + [expenses.appendingPathComponent("ExpenseRow.swift")]
    var keys: Set<String> = [
      // The menu, and texts the scanner does not recognise.
      "Scan receipt", "Scan several receipts", "Plan a purchase", "Recurring", "Plan next month",
      "Adjust monthly budget", "Adjust pillar targets", "Add pillar", "Household partner", "Alert settings",
      "Import spreadsheet", "Delete this month plan", "Delete planned item", "Your partner", "Search spending", "Monthly", "Weekly", "Paid"
    ]
    for file in files {
      keys.formUnion(CadenceStringsTests.literals(in: try String(contentsOf: file, encoding: .utf8)))
    }

    // Guards against a scanner that silently finds nothing.
    XCTAssertGreaterThan(keys.count, 50, "Found only \(keys.count) Budget strings")
    XCTAssertEqual(keys.subtracting(translated).sorted(), [], "Budget strings without pt-PT")
  }
}
