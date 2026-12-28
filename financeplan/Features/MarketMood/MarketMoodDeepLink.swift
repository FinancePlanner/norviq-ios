import Foundation

/// Where a market mood push or link points: the Markets screen.
///
/// The backend sends category `MARKET_MOOD`, thread `market-mood` and a payload
/// of `type` (`market_mood`) and `deepLink` (`financeplan://market/mood`).
nonisolated enum MarketMoodDeepLink {
  static let category = "MARKET_MOOD"
  static let threadIdentifier = "market-mood"
  static let payloadType = "market_mood"

  static func matches(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), AssistantDeepLink.schemes.contains(scheme) else { return false }
    return url.host?.lowercased() == "market"
      && url.pathComponents.first { $0 != "/" }?.lowercased() == "mood"
  }

  static func matches(_ string: String?) -> Bool {
    string.flatMap(URL.init(string:)).map(matches) ?? false
  }
}

extension Notification.Name {
  /// Posted by `ContentView` when a market mood push or link should open Markets.
  static let openMarketMoodFromPushNotification = Notification.Name("openMarketMoodFromPushNotification")
}
