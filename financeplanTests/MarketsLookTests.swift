import SwiftUI
import UIKit
import XCTest
@testable import financeplan

/// The heat map can be read: white text keeps its contrast on every tile, and
/// no text is drawn under 11 points.
@MainActor
final class MarketsLookTests: XCTestCase {
  private func luminance(_ color: Color, _ style: UIUserInterfaceStyle) -> Double {
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
      .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    func linear(_ value: CGFloat) -> Double {
      value <= 0.03928 ? Double(value) / 12.92 : pow((Double(value) + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  func testWhiteTextPassesOnEveryTileInBothAppearances() async {
    for style in [UIUserInterfaceStyle.light, .dark] {
      for step in -12...12 {
        let change = Double(step) / 4
        let contrast = 1.05 / (luminance(MarketsPalette.heat(change), style) + 0.05)
        XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(change)% in \(style == .dark ? "dark" : "light")")
      }
    }
  }

  func testAChangeThatPrintsAsZeroHasNoDirection() async {
    XCTAssertEqual(MarketsPalette.change(0.004), .secondary)
    XCTAssertEqual(MarketsPalette.change(0.01), AppTheme.Colors.gain)
    XCTAssertEqual(MarketsPalette.change(-0.01), AppTheme.Colors.loss)
  }

  func testALargeTileShowsNameAndChange() async throws {
    let label = try XCTUnwrap(HeatTileLabel(symbol: "NVDA", change: "+1.8%", size: CGSize(width: 130, height: 150)))
    XCTAssertEqual(label.symbolSize, 17)
    XCTAssertEqual(try XCTUnwrap(label.changeSize), 13)
  }

  /// "V" fits where "GOOGL" does not: the width is measured, not guessed.
  func testASmallTileKeepsAShortName() async {
    let size = CGSize(width: 32, height: 30)
    XCTAssertNotNil(HeatTileLabel(symbol: "V", change: "+0.7%", size: size))
    XCTAssertNil(HeatTileLabel(symbol: "GOOGL", change: "+0.9%", size: size))
  }

  func testNothingIsDrawnUnderElevenPointsOrOutsideItsTile() async {
    for symbol in ["V", "JNJ", "BRK.B", "GOOGL"] {
      for width in stride(from: 8.0, through: 160, by: 6) {
        for height in stride(from: 8.0, through: 160, by: 6) {
          for scale in [1.0, 1.4, 3.1] {
            let size = CGSize(width: width, height: height)
            guard let label = HeatTileLabel(symbol: symbol, change: "\u{2212}12.3%", size: size, textScale: scale)
            else { continue }
            XCTAssertGreaterThanOrEqual(label.symbolSize, 11)
            XCTAssertGreaterThanOrEqual(label.changeSize ?? 11, 11)
            let lines = label.symbolSize * 1.2 + (label.changeSize.map { $0 * 1.2 + 1 } ?? 0)
            XCTAssertLessThanOrEqual(lines, height, "\(symbol) in \(width)x\(height) at \(scale)")
          }
        }
      }
    }
  }
}
