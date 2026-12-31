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

  // MARK: - Text size, colour and weight

  private let longLabel = "Valor médio investido em cada posição aberta da carteira"
  private let longValue = "1\u{00A0}234\u{00A0}567\u{00A0}890,12\u{00A0}€"

  /// The height a view takes at a width. `largestText` sets SwiftUI's text
  /// size, which the tile's limits follow. The app's fonts follow the device
  /// setting, which a test cannot change, so long texts stand in for large ones.
  @MainActor
  private func height(width: CGFloat, largestText: Bool, of view: some View) -> CGFloat {
    UIHostingController(
      rootView: view
        .environment(\.dynamicTypeSize, largestText ? .accessibility5 : .large)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    )
    .sizeThatFits(in: CGSize(width: width, height: 10000)).height
  }

  /// The texts of a tile, each limited only as asked.
  @MainActor
  private func texts(
    _ label: String,
    _ labelType: Typography,
    value: String,
    weight: TypographyFontWeight?,
    labelLines: Int? = nil,
    valueLines: Int? = nil,
    scale: CGFloat = 0.6
  ) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(verbatim: label).typography(labelType).lineLimit(labelLines)
      Text(verbatim: value)
        .typography(.numeric, weight: weight)
        .monospacedDigit()
        .lineLimit(valueLines)
        .minimumScaleFactor(scale)
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }

  @MainActor
  func testPlainLabelIsNotCutAtTheLargestTextSize() {
    let label = "\(longLabel) \(longLabel)"
    for width in [CGFloat(140), 280] {
      let message = "\(width) pt"
      let tile = height(
        width: width, largestText: true,
        of: MetricTile(LocalizedStringKey(label), value: "12", surface: .plain)
      )
      let whole = height(width: width, largestText: true, of: texts(label, .caption, value: "12", weight: .semibold))
      let limited = height(
        width: width, largestText: true,
        of: texts(label, .caption, value: "12", weight: .semibold, labelLines: 2)
      )
      XCTAssertEqual(tile, whole, accuracy: 1, message)
      // Guards the test itself: this label does not fit in two lines.
      XCTAssertGreaterThan(whole, limited, message)
    }
  }

  /// A value too long for the width shrinks as far as it may, then stays on its
  /// line: 0.55 at usual text sizes, 0.4 at accessibility sizes.
  @MainActor
  func testPlainValueStaysOnOneLineAtEveryTextSize() {
    let value = "\(longValue) \(longValue) \(longValue)"
    for width in [CGFloat(140), 280] {
      for largestText in [false, true] {
        let tile = height(width: width, largestText: largestText, of: MetricTile("Cash", value: value, surface: .plain))
        let oneLine = height(
          width: width, largestText: largestText,
          of: texts("Cash", .caption, value: value, weight: .semibold, valueLines: 1, scale: largestText ? 0.4 : 0.55)
        )
        XCTAssertEqual(tile, oneLine, accuracy: 1, "\(width) pt, largest text: \(largestText)")
      }
    }
  }

  /// The width of a value in the plain tile's font at a text size, shrunk as
  /// far as the tile lets it.
  @MainActor
  private func shrunkWidth(_ value: String, at size: DynamicTypeSize) -> CGFloat {
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    let full = TypographyStyle(.numeric, weight: .semibold).uiFont(compatibleWith: traits)
    let scale = MetricTile.valueScale(surface: .plain, isAccessibilitySize: size.isAccessibilitySize)
    let shrunk = UIFont.monospacedDigitSystemFont(ofSize: full.pointSize * scale, weight: .semibold)
    return (value as NSString).size(withAttributes: [.font: shrunk]).width
  }

  @MainActor
  func testHowFarAValueMayShrink() {
    XCTAssertEqual(MetricTile.valueScale(surface: .raised, isAccessibilitySize: false), 0.6)
    XCTAssertEqual(MetricTile.valueScale(surface: .raised, isAccessibilitySize: true), 0.6)
    XCTAssertEqual(MetricTile.valueScale(surface: .plain, isAccessibilitySize: false), 0.55)
    XCTAssertEqual(MetricTile.valueScale(surface: .plain, isAccessibilitySize: true), 0.4)
  }

  /// 280 pt only: in half that width the longest value does not fit at
  /// accessibility sizes, where a module shows one column.
  @MainActor
  func testLongestValueFitsOnOneLineAtAccessibilitySizes() {
    for size in [DynamicTypeSize.accessibility3, .accessibility5] {
      XCTAssertLessThanOrEqual(shrunkWidth(longValue, at: size), 280, "\(size)")
    }
  }

  /// Below the accessibility sizes a module can show two columns. On a 320 pt
  /// phone, with 16 pt beside the module, 12 pt of padding and 16 pt between
  /// the columns, each is 124 pt wide.
  @MainActor
  func testLongestValueFitsInHalfAModuleOnTheNarrowestPhone() {
    for size in DynamicTypeSize.allCases where !size.isAccessibilitySize {
      XCTAssertLessThanOrEqual(shrunkWidth(longValue, at: size), 124, "\(size)")
    }
  }

  @MainActor
  func testRaisedLabelStillStopsAtTwoLines() {
    let padding = 2 * AppTheme.Spacing.md
    for largestText in [false, true] {
      let tile = height(
        width: 140, largestText: largestText,
        of: MetricTile(LocalizedStringKey(longLabel), value: "12", valueStyle: .compact)
      )
      let capped = height(
        width: 140 - padding, largestText: largestText,
        of: texts(longLabel, .label, value: "12", weight: nil, labelLines: 2, valueLines: 1)
      )
      let whole = height(
        width: 140 - padding, largestText: largestText, of: texts(longLabel, .label, value: "12", weight: nil)
      )
      XCTAssertEqual(tile, capped + padding, accuracy: 1, "largest text: \(largestText)")
      XCTAssertLessThan(capped, whole, "largest text: \(largestText)")
    }
  }

  @MainActor
  func testPlainValueIsSemibold() {
    func replica(_ weight: TypographyFontWeight?) -> some View {
      Text(verbatim: longValue).typography(.numeric, weight: weight).monospacedDigit()
    }
    let tile = idealSize(MetricTile("Cash", value: longValue, surface: .plain)).width
    XCTAssertEqual(tile, idealSize(replica(.semibold)).width, accuracy: 0.5)
    XCTAssertGreaterThan(tile, idealSize(replica(nil)).width + 1)
  }

  @MainActor
  func testChangeIsDrawnWithItsBasisAndSpokenInFull() throws {
    let long = DeltaText.Model(
      glyph: "\u{25BC}",
      text: "\u{25BC} \u{2212}12.4% compared with the previous quarter",
      accessibilityLabel: "down \u{2212}12.4% compared with the previous quarter",
      tone: .loss
    )
    let tile = idealSize(MetricTile("Cash", value: "12", surface: .plain, change: long))
    let drawn = idealSize(Text(verbatim: long.text).typography(.caption, weight: .semibold).monospacedDigit())
    XCTAssertEqual(tile.width, drawn.width, accuracy: 0.5)
    // Rendering cannot show what VoiceOver says.
    let text = try source("financeplan/Components/MetricTile.swift")
    XCTAssertTrue(text.contains(".accessibilityLabel(supporting.accessibilityLabel)"))
  }

  @MainActor
  func testTheChangeIsSemiboldOnlyOnThePlainSurface() {
    let long = DeltaText.Model(
      glyph: "\u{25B2}", text: "\u{25B2} +12.4% compared with the previous quarter",
      accessibilityLabel: "up +12.4% compared with the previous quarter", tone: .gain
    )
    func drawn(_ weight: TypographyFontWeight?) -> CGFloat {
      idealSize(Text(verbatim: long.text).typography(.caption, weight: weight).monospacedDigit()).width
    }
    XCTAssertGreaterThan(drawn(.semibold), drawn(nil) + 1)
    XCTAssertEqual(
      idealSize(MetricTile("Cash", value: "12", surface: .plain, change: long)).width, drawn(.semibold), accuracy: 0.5
    )
    XCTAssertEqual(
      idealSize(MetricTile("Cash", value: "12", change: long)).width, drawn(nil) + 2 * AppTheme.Spacing.md, accuracy: 0.5
    )
  }

  func testCaptionColourFollowsTheSurface() throws {
    let text = try source("financeplan/Components/MetricTile.swift")
    XCTAssertTrue(text.contains("surface == .plain ? AppTheme.Colors.secondaryText : AppTheme.Colors.tertiaryText"))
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
