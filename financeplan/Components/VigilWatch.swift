import Foundation
import SwiftUI

/// WATCH domain eyebrows — canonical strings from docs/vigil-identity.md.
enum VigilWatch: Equatable {
  case wealth
  case wealthPlan
  case wealthImport
  case plan
  case today
  case spending
  case intelligence
  case settings(LocalizedStringResource)
  case reports
  case account
  case auth(LocalizedStringResource)
  case vigilActive

  /// In the app's language: headers show it as it is.
  var eyebrow: String {
    switch self {
    case .wealth:
      String(localized: "Wealth")
    case .wealthPlan:
      String(localized: "Wealth · Plan")
    case .wealthImport:
      String(localized: "Wealth · Import")
    case .plan:
      String(localized: "Plan")
    case .today:
      String(localized: "Today")
    case .spending:
      String(localized: "Spending")
    case .intelligence:
      String(localized: "Intelligence")
    case .settings(let section):
      String(localized: "Settings · \(String(localized: section))")
    case .reports:
      String(localized: "Reports")
    case .account:
      String(localized: "Account")
    case .auth(let label):
      String(localized: label)
    case .vigilActive:
      String(localized: "Vigil")
    }
  }
}

enum VigilNavigationTitle {
  /// Empty nav title under Vigil (in-content header carries the label); classic keeps `title`.
  static func display(_ title: String) -> String {
    ""
  }
}
