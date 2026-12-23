import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

final class CadenceZoneStyleTests: XCTestCase {
  private var root: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
  }

  func testEveryZoneHasATitleAndAnAccessibilityLabel() {
    for kind in CadenceZoneKind.allCases {
      let style = CadenceZoneStyle.of(kind)
      XCTAssertFalse(style.titleKey.isEmpty, "\(kind)")
      XCTAssertFalse(style.accessibilityLabel.isEmpty, "\(kind)")
    }
  }

  func testOnlyTheTwoDeepestZonesAreGolden() {
    let golden = CadenceZoneKind.allCases.filter { CadenceZoneStyle.of($0).isGolden }
    XCTAssertEqual(golden, [.x4, .x3])
  }

  func testMultiplierTextFollowsTheZone() {
    XCTAssertEqual(CadenceZoneStyle.of(.x4).multiplierText, "4x")
    XCTAssertEqual(CadenceZoneStyle.of(.x3).multiplierText, "3x")
    XCTAssertEqual(CadenceZoneStyle.of(.x2).multiplierText, "2x")
    XCTAssertEqual(CadenceZoneStyle.of(.steady).multiplierText, "1x")
    XCTAssertEqual(CadenceZoneStyle.of(.extended).multiplierText, "1x")
    XCTAssertEqual(CadenceZoneStyle.of(.veryExtended).multiplierText, "1x")
    XCTAssertEqual(CadenceZoneStyle.of(.insufficient).multiplierText, "")
  }

  func testUnknownLooksLikeInsufficient() {
    let unknown = CadenceZoneStyle.of(.unknown)
    let insufficient = CadenceZoneStyle.of(.insufficient)
    XCTAssertEqual(unknown.titleKey, insufficient.titleKey)
    XCTAssertEqual(unknown.colorName, insufficient.colorName)
    XCTAssertFalse(unknown.isGolden)
  }

  func testZoneColoursAreTheCadenceTokensNotTheLossRed() {
    let names = CadenceZoneKind.allCases.map { CadenceZoneStyle.of($0).colorName }
    XCTAssertFalse(names.contains { $0.contains("Loss") })
    XCTAssertEqual(CadenceZoneStyle.of(.x4).colorName, "VigilCadenceX4")
    XCTAssertEqual(CadenceZoneStyle.of(.veryExtended).colorName, "VigilCadenceVeryExtended")
  }

  func testEveryZoneColourSetExists() {
    let theme = root.appendingPathComponent("financeplan/Assets.xcassets/Theme")
    for name in Set(CadenceZoneKind.allCases.map { CadenceZoneStyle.of($0).colorName }) {
      let path = theme.appendingPathComponent("\(name).colorset/Contents.json").path
      XCTAssertTrue(FileManager.default.fileExists(atPath: path), name)
    }
  }

  func testTitlesHavePortugueseTranslations() throws {
    let data = try Data(contentsOf: root.appendingPathComponent("financeplan/Localizable.xcstrings"))
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(json["strings"] as? [String: Any])
    for kind in CadenceZoneKind.allCases {
      let key = CadenceZoneStyle.of(kind).titleKey
      let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
      let pt = ((entry["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      XCTAssertNotNil(pt?["value"] as? String, "\(key) has no pt-PT")
    }
  }
}
