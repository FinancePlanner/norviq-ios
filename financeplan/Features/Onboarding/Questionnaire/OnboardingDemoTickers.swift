import Foundation

/// Static demo data used by the demo build (swipe-to-build) and value reveal steps.
/// A ticker here is a symbol, a name and a plain description of what the company or fund
/// is. It carries no price, chart or other figure: PRODUCT.md forbids invented prices,
/// even in illustrations, and onboarding runs before sign-in with no live data.
struct OnboardingDemoTicker: Identifiable, Equatable {
  let id: String
  let symbol: String
  let name: String
  let blurb: String
  let tags: [String]
  let glyphSystemName: String
}

enum OnboardingDemoTickers {
  static let all: [OnboardingDemoTicker] = [
    OnboardingDemoTicker(
      id: "AAPL",
      symbol: "AAPL",
      name: "Apple",
      blurb: "Makes the iPhone and the Mac, and sells services on top of them.",
      tags: ["Tech", "Mega-cap"],
      glyphSystemName: "applelogo"
    ),
    OnboardingDemoTicker(
      id: "MSFT",
      symbol: "MSFT",
      name: "Microsoft",
      blurb: "Sells cloud computing (Azure) and business software.",
      tags: ["Tech", "Mega-cap"],
      glyphSystemName: "cube.transparent.fill"
    ),
    OnboardingDemoTicker(
      id: "NVDA",
      symbol: "NVDA",
      name: "NVIDIA",
      blurb: "Designs the chips used in graphics and AI computing.",
      tags: ["Tech", "Semis"],
      glyphSystemName: "cpu.fill"
    ),
    OnboardingDemoTicker(
      id: "GOOG",
      symbol: "GOOG",
      name: "Alphabet",
      blurb: "Runs Google Search, YouTube, Google Cloud and Android.",
      tags: ["Tech", "Mega-cap"],
      glyphSystemName: "magnifyingglass.circle.fill"
    ),
    OnboardingDemoTicker(
      id: "AMZN",
      symbol: "AMZN",
      name: "Amazon",
      blurb: "Runs an online store and the AWS cloud business.",
      tags: ["Tech", "E-com"],
      glyphSystemName: "shippingbox.fill"
    ),
    OnboardingDemoTicker(
      id: "TSLA",
      symbol: "TSLA",
      name: "Tesla",
      blurb: "Makes electric vehicles and energy storage products.",
      tags: ["Auto", "Energy"],
      glyphSystemName: "bolt.car.fill"
    ),
    OnboardingDemoTicker(
      id: "VTI",
      symbol: "VTI",
      name: "Vanguard Total Stock Market ETF",
      blurb: "A fund that holds nearly every listed US company.",
      tags: ["ETF", "Diversified"],
      glyphSystemName: "chart.line.uptrend.xyaxis"
    ),
    OnboardingDemoTicker(
      id: "VOO",
      symbol: "VOO",
      name: "Vanguard S&P 500 ETF",
      blurb: "A fund that tracks the S&P 500 index.",
      tags: ["ETF", "Index"],
      glyphSystemName: "chart.bar.fill"
    )
  ]

  /// Reorder cards so categories the user prefers (holdings step) surface first.
  /// Stable order preserved within each tier.
  static func ordered(forHoldings holdings: Set<OnboardingHoldingType>) -> [OnboardingDemoTicker] {
    guard !holdings.isEmpty else { return all }

    let prefersETF = holdings.contains(.indexFunds)
    let prefersIndividual = holdings.contains(.individualStocks)
    let prefersDividend = holdings.contains(.dividendPayers)

    return all.sorted { lhs, rhs in
      score(for: lhs, prefersETF: prefersETF, prefersIndividual: prefersIndividual, prefersDividend: prefersDividend)
        > score(for: rhs, prefersETF: prefersETF, prefersIndividual: prefersIndividual, prefersDividend: prefersDividend)
    }
  }

  /// Fallback picks when the user swipes left on every demo card.
  static let fallbackPicks: [String] = ["VTI", "AAPL", "MSFT"]

  private static func score(
    for ticker: OnboardingDemoTicker,
    prefersETF: Bool,
    prefersIndividual: Bool,
    prefersDividend: Bool
  ) -> Int {
    var score = 0
    let isETF = ticker.tags.contains("ETF")
    if prefersETF, isETF { score += 2 }
    if prefersIndividual, !isETF { score += 1 }
    if prefersDividend, ["VOO", "VTI", "MSFT", "AAPL"].contains(ticker.symbol) { score += 1 }
    return score
  }
}
