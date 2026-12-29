import StockPlanShared
import XCTest

@testable import financeplan

/// Every text of the receipt scanners, of the forms they fill in and of the sheet
/// that changes the budget's currency has a pt-PT translation. The texts are read from the sources, so a new one can't slip
/// through.
@MainActor
final class ReceiptScanStringsTests: XCTestCase {
  nonisolated deinit {}

  private static let sources = [
    "Features/Receipts/ReceiptScannerView.swift",
    "Features/Receipts/ReceiptFormFill.swift",
    "Features/Receipts/ExpenseFormViews.swift",
    "Features/Receipts/ReceiptBatchImportSheet.swift",
    "Features/Receipts/ReceiptBatchImportViewModel.swift",
    "Features/Home/HomeQuickExpenseSheet.swift",
    "Features/Expenses/NetSalaryEditorSheet.swift",
    "Features/Expenses/MonthlyBudgetEditor.swift"
  ]

  /// Literals that start with a capital letter or a digit. Identifiers and the
  /// names of symbols start with a small letter. Interpolations become `§`.
  private static func texts(in source: String) -> Set<String> {
    let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    let interpolation = /\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/
    let literal = /"([\p{Lu}0-9][^"\\\n]*)"/
    return Set(code.replacing(interpolation, with: "§").matches(of: literal).map { String($0.1) })
      // Currency codes.
      .filter { $0.wholeMatch(of: /[A-Z]{3}/) == nil }
  }

  /// One text, or one for each number: both have to be there.
  private static func isTranslated(_ localization: [String: Any]?) -> Bool {
    func hasText(_ entry: [String: Any]?) -> Bool { (entry?["stringUnit"] as? [String: Any])?["value"] is String }
    guard let plural = (localization?["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]] else {
      return hasText(localization)
    }
    return hasText(plural["one"]) && hasText(plural["other"])
  }

  func testEveryScanTextHasPortuguese() throws {
    let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let catalogData = try Data(contentsOf: repo.appending(path: "financeplan/Localizable.xcstrings"))
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogData) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let translated = strings.filter { _, entry in
      let portuguese = (entry["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any]
      return Self.isTranslated(portuguese)
    }
    let keys = Set(translated.keys.map(CadenceStringsTests.normalized))

    var texts: Set<String> = []
    for source in Self.sources {
      texts.formUnion(Self.texts(in: try String(contentsOf: repo.appending(path: "financeplan/\(source)"), encoding: .utf8)))
    }
    // Quick Add shows the planner's own message when saving fails.
    let planner = repo.appending(path: "financeplan/Features/Expenses/BudgetPlannerViewModel.swift")
    let message = #"String(localized: "Could not record spend: \("#
    XCTAssertTrue(try String(contentsOf: planner, encoding: .utf8).contains(message), "The message is not localized")
    texts.insert("Could not record spend: §")
    // Guards against a reader that silently finds nothing.
    XCTAssertGreaterThan(texts.count, 35)
    XCTAssertTrue(texts.contains("Is your budget in §?"), "Interpolations are not read")
    XCTAssertEqual(texts.subtracting(keys).sorted(), [], "Scan texts without pt-PT")
  }

  /// The app's own language setting decides, at once and not after a restart.
  func testPillarsFollowTheLanguageSetting() {
    let defaults = UserDefaults.standard
    let saved = defaults.string(forKey: AppLanguage.storageKey)
    defer { defaults.set(saved, forKey: AppLanguage.storageKey) }

    defaults.set(AppLanguage.portuguesePortugal.rawValue, forKey: AppLanguage.storageKey)
    XCTAssertEqual(BudgetPillar.allCases.map(\.title), ["Fundamentais", "Eu do futuro", "Lazer"])
    XCTAssertEqual(BudgetPillar.fun.subtitle, "Estilo de vida, viagens e despesas não essenciais.")
    defaults.set(AppLanguage.english.rawValue, forKey: AppLanguage.storageKey)
    XCTAssertEqual(BudgetPillar.allCases.map(\.title), ["Fundamentals", "Future You", "Fun"])
    XCTAssertEqual(BudgetPillar.fun.subtitle, "Lifestyle, travel, and discretionary spending.")
    // The user named it.
    XCTAssertEqual(("petCare" as BudgetPillar).title, "Pet Care")
  }

  func testAnUnnamedReceiptHasAPortugueseTitle() {
    let draft = ReceiptDraft(total: 5, taxId: "500000001", confidence: 1, source: .qr)
    let fill = ReceiptFormFill(
      ReceiptScan(draft: draft, suggestion: nil), locale: Locale(identifier: "pt_PT")
    )
    XCTAssertEqual(fill.title, "Recibo · 500000001")
  }
}
