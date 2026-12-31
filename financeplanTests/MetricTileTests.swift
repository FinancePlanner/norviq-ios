import SwiftUI
import XCTest
@testable import financeplan

/// `MetricTile` replaces the three hand-rolled metric tiles (DS 2.0 P2b).
final class MetricTileTests: XCTestCase {
  private var root: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private func source(_ relativePath: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
  }

  private func swiftFiles() throws -> [URL] {
    let base = root.appendingPathComponent("financeplan")
    let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
    var files: [URL] = []
    while let url = walker?.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      files.append(url)
    }
    return files
  }

  func testNoDuplicateTileTypesRemain() throws {
    let files = try swiftFiles()
    XCTAssertFalse(files.isEmpty)
    for url in files {
      let text = try String(contentsOf: url, encoding: .utf8)
      XCTAssertFalse(text.contains("struct MetricItem: View"), "\(url.lastPathComponent)")
      XCTAssertFalse(text.contains("struct SummaryMetric: View"), "\(url.lastPathComponent)")
      XCTAssertFalse(text.contains("struct PortfolioMetricPill"), "\(url.lastPathComponent)")
    }
  }

  func testCommentedOutCopyIsGone() throws {
    let text = try source("financeplan/Features/Expenses/BudgetCategoryDetailsScreen.swift")
    XCTAssertFalse(text.contains("//private struct MetricItem"))
  }

  func testMetricTileUsesControlRadiusToken() throws {
    let text = try source("financeplan/Components/MetricTile.swift")
    XCTAssertTrue(text.contains("AppTheme.Radius.control"))
    XCTAssertNil(text.range(of: #"cornerRadius:\s*[0-9]"#, options: .regularExpression))
  }

  func testValueNeverWrapsMidNumber() throws {
    let text = try source("financeplan/Components/MetricTile.swift")
    XCTAssertTrue(text.contains(".lineLimit(1)"))
    XCTAssertTrue(text.contains(".minimumScaleFactor("))
  }

  func testHeroRowUsesCompactValues() throws {
    let text = try source("financeplan/Features/Portfolio/PortfolioHeroCard.swift")
    for label in ["\"Positions\"", "\"Avg / position\"", "\"Cash\""] {
      let start = try XCTUnwrap(text.range(of: "MetricTile(\(label)") ?? text.range(of: "MetricTile(\n            \(label)"))
      let tail = String(text[start.lowerBound...])
      let call = String(tail.prefix(upTo: tail.range(of: ")\n")?.upperBound ?? tail.endIndex))
      XCTAssertTrue(call.contains("valueStyle: .compact"), "\(label) must be compact")
    }
    XCTAssertTrue(text.contains(".fixedSize(horizontal: false, vertical: true)"))
  }

  func testCompactStyleUsesNumericTypography() throws {
    let text = try source("financeplan/Components/MetricTile.swift")
    XCTAssertTrue(text.contains("case regular, compact"))
    XCTAssertTrue(text.contains("case .compact: .numeric"))
    XCTAssertTrue(text.contains("case .regular: .metricNumber"))
    XCTAssertTrue(text.contains("maxHeight: .infinity"))
  }

  // MARK: - Surface and change

  private let change = DeltaText.Model(
    glyph: "\u{25B2}",
    text: "\u{25B2} +1.2% vs Q2",
    accessibilityLabel: "up +1.2% vs Q2",
    tone: .gain
  )

  @MainActor
  func testDefaultSurfaceIsRaised() {
    XCTAssertEqual(MetricTile("Cash", value: "12").surface, .raised)
  }

  func testChangeReplacesCaption() {
    let expected = MetricTile.SupportingText(text: change.text, accessibilityLabel: change.accessibilityLabel)
    XCTAssertEqual(MetricTile.supportingText(change: change, caption: "of 40"), expected)
    XCTAssertEqual(MetricTile.supportingText(change: change, caption: nil), expected)
    XCTAssertEqual(
      MetricTile.supportingText(change: nil, caption: "of 40"),
      MetricTile.SupportingText(text: "of 40", accessibilityLabel: "of 40")
    )
    XCTAssertNil(MetricTile.supportingText(change: nil, caption: nil))
  }

  @MainActor
  private func idealSize(_ view: some View) -> CGSize {
    UIHostingController(rootView: view.fixedSize())
      .sizeThatFits(in: CGSize(width: 1000, height: 1000))
  }

  /// The bare texts of a tile, to measure what a surface adds around them.
  @MainActor
  private func bareFigures(label: Typography, weight: TypographyFontWeight?) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(verbatim: "Average per position").typography(label)
      Text(verbatim: "12").typography(.numeric, weight: weight).monospacedDigit()
    }
  }

  @MainActor
  func testPlainSurfaceHasNoPadding() {
    let raised = idealSize(MetricTile("Average per position", value: "12", valueStyle: .compact))
    let raisedTexts = idealSize(bareFigures(label: .label, weight: nil))
    let plain = idealSize(MetricTile("Average per position", value: "12", surface: .plain))
    let plainTexts = idealSize(bareFigures(label: .caption, weight: .semibold))
    let padding = 2 * AppTheme.Spacing.md

    XCTAssertEqual(raised.width, raisedTexts.width + padding, accuracy: 1)
    XCTAssertEqual(raised.height, raisedTexts.height + padding, accuracy: 1)
    XCTAssertEqual(plain.width, plainTexts.width, accuracy: 1)
    XCTAssertEqual(plain.height, plainTexts.height, accuracy: 1)
  }

  @MainActor
  private func alphaAtTrailingEdge(_ tile: MetricTile) throws -> UInt8 {
    let renderer = ImageRenderer(content: tile.frame(width: 160).fixedSize(horizontal: false, vertical: true))
    let image = try XCTUnwrap(renderer.cgImage)
    let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: image.width - 3, y: image.height / 2, width: 1, height: 1)))
    var rgba = [UInt8](repeating: 0, count: 4)
    try rgba.withUnsafeMutableBytes { buffer in
      let context = try XCTUnwrap(CGContext(
        data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return rgba[3]
  }

  @MainActor
  func testOnlyRaisedSurfaceDrawsABackground() throws {
    XCTAssertGreaterThan(try alphaAtTrailingEdge(MetricTile("Cash", value: "12")), 0)
    XCTAssertEqual(try alphaAtTrailingEdge(MetricTile("Cash", value: "12", surface: .plain)), 0)
  }

  @MainActor
  func testChangeIsDrawnInsteadOfTheCaptionOnBothSurfaces() {
    for surface in [MetricTile.Surface.raised, .plain] {
      let bare = idealSize(MetricTile("Cash", value: "12", surface: surface))
      let changed = idealSize(MetricTile("Cash", value: "12", surface: surface, change: change))
      let both = idealSize(MetricTile(
        "Cash", value: "12", caption: "A caption far wider than the change", surface: surface, change: change
      ))
      XCTAssertGreaterThan(changed.height, bare.height, "\(surface)")
      XCTAssertEqual(both.width, changed.width, accuracy: 1, "\(surface)")
      XCTAssertEqual(both.height, changed.height, accuracy: 1, "\(surface)")
    }
  }

  // MARK: - String catalog

  private func catalogValue(_ key: String, _ language: String) throws -> String? {
    let data = try Data(contentsOf: root.appendingPathComponent("financeplan/Localizable.xcstrings"))
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(json["strings"] as? [String: Any])
    guard let entry = strings[key] as? [String: Any],
          let locs = entry["localizations"] as? [String: Any],
          let loc = locs[language] as? [String: Any],
          let unit = loc["stringUnit"] as? [String: Any]
    else { return nil }
    return unit["value"] as? String
  }

  func testBudgetTileLabelsHavePortugueseTranslations() throws {
    XCTAssertEqual(try catalogValue("Planned", "pt-PT"), "Planeado")
    XCTAssertEqual(try catalogValue("Left", "pt-PT"), "Restante")
    XCTAssertEqual(try catalogValue("Goal", "pt-PT"), "Objetivo")
    XCTAssertEqual(try catalogValue("Actual", "pt-PT"), "Real")
  }

  func testDeltaAccessibilityKeysCarryThePercent() throws {
    XCTAssertEqual(try catalogValue("up %@", "pt-PT"), "em alta %@")
    XCTAssertEqual(try catalogValue("down %@", "pt-PT"), "em baixa %@")
    XCTAssertNotNil(try catalogValue("unchanged %@", "pt-PT"))
    for old in ["up", "down", "unchanged"] {
      XCTAssertNil(try catalogValue(old, "pt-PT"), "bare key \(old) should be gone")
    }
  }
}
