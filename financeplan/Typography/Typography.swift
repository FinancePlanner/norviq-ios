import SwiftUI

public enum Typography {
  // Display & Headings
  case display
  case heading
  case hero
  case title
  case headline
  /// Brygada 1918: page titles and the Home greeting only.
  case displayTitle
  /// The same face at the size of a collapsed navigation bar title.
  case inlineDisplayTitle

  // Financial data
  case displayNumber
  case metricNumber
  case numeric
  case numericSmall

  // Body content
  case body
  case small
  case mini
  case nano
  case tiny

  // Metadata & Support
  case caption
  case footnote
  case overline

  // Functional roles
  case button
  case label
  case code
  case link
}

extension Typography {
  public var defaultWeight: TypographyFontWeight {
    switch self {
    case .button, .display, .heading, .hero, .title:
      .bold
    case .displayNumber, .displayTitle, .headline, .inlineDisplayTitle, .metricNumber:
      .semibold
    default:
      .regular
    }
  }
}
