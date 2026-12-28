import Factory
import Foundation
import Observation
import StockPlanShared

/// What the market mood card and line show. Nil while the server has no
/// reading. The score describes the market and predicts nothing, and no text
/// here says what to do about it.
///
/// Bands and labels are string catalogue keys, looked up when drawn, so they
/// follow an in-app language change like the text around them.
nonisolated struct MarketMoodModel: Equatable, Sendable {
  struct Comparison: Equatable, Sendable {
    let label: String
    let score: Int
    let band: String
  }

  struct Input: Equatable, Sendable {
    let label: String
    let score: Int
  }

  /// Where the bands meet, for the scale.
  static let bandEdges = [0, 25, 45, 55, 75, 100]

  let score: Int
  let band: String
  let asOf: String?
  /// An earlier reading the server does not have is left out, never shown as 0.
  let comparisons: [Comparison]
  let inputs: [Input]

  init?(_ response: MarketMoodResponse) {
    guard response.status == "ready", let score = response.score, (0...100).contains(score) else { return nil }
    self.score = score
    self.band = Self.title(response.band ?? .unknown, score: score)
    self.asOf = response.asOf
    self.comparisons = (response.comparisons ?? []).compactMap { item in
      Self.periodLabel(item.period).map { Comparison(label: $0, score: item.score, band: Self.title(item.band, score: item.score)) }
    }
    self.inputs = (response.inputs ?? []).compactMap { item in
      Self.inputLabel(item.key).map { Input(label: $0, score: item.score) }
    }
  }

  /// The segment of the scale the score is in.
  var segment: Int { Self.segment(of: score) }

  /// The server's bands: 45 and 55 are neutral, 75 is greed.
  private static func segment(of score: Int) -> Int {
    switch score {
    case ..<25: 0
    case ..<45: 1
    case ...55: 2
    case ...75: 3
    default: 4
    }
  }

  /// Never empty: a band this version does not know falls back to the score's own.
  static func title(_ band: MarketMoodBand, score: Int) -> String {
    switch band {
    case .extremeFear: "Extreme fear"
    case .fear: "Fear"
    case .neutral: "mood.neutral"
    case .greed: "Greed"
    case .extremeGreed: "Extreme greed"
    case .unknown:
      title([.extremeFear, .fear, .neutral, .greed, .extremeGreed][segment(of: score)], score: score)
    }
  }

  private static func periodLabel(_ period: String) -> String? {
    switch period {
    case "previous_close": "Previous close"
    case "week": "1 week ago"
    case "month": "1 month ago"
    case "year": "1 year ago"
    default: nil
    }
  }

  /// Each name says what a high score means, so "99" never reads as "very volatile".
  private static func inputLabel(_ key: String) -> String? {
    switch key {
    case "trend": "S&P 500 above its average"
    case "volatility": "Low volatility"
    case "breadth": "Large companies above their average"
    case "treasuries": "Stocks ahead of Treasuries"
    case "junk": "Risky bonds ahead of Treasuries"
    default: nil
    }
  }

  /// "24 Dec 2026" in the app's language.
  static func dayLabel(_ raw: String?, locale: Locale) -> String? {
    guard let date = MarketBriefFormat.tradingDate(raw) else { return nil }
    var style = Date.FormatStyle(timeZone: MarketBriefFormat.tradingTimeZone).day().month(.abbreviated).year()
    style.locale = locale
    return date.formatted(style)
  }
}

/// Loads the reading for one screen. The card is an extra there, so a failure
/// shows nothing rather than an error; a reading already up stays, with its date.
@MainActor
@Observable
final class MarketMoodViewModel {
  nonisolated deinit {}

  private(set) var mood: MarketMoodModel?
  private let service: any MarketMoodServicing

  init(service: any MarketMoodServicing = Container.shared.marketMoodService()) {
    self.service = service
  }

  func load() async {
    do {
      mood = MarketMoodModel(try await service.mood())
    } catch {
      if (error as? any HTTPClientError)?.statusCode == 404 { mood = nil }
    }
  }
}
