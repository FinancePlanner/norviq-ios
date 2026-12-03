import SwiftUI

/// The greeting for an hour of the day. One source for the toolbar title and
/// anything else on Today that greets.
nonisolated enum TodayGreeting {
  static func text(hour: Int) -> String {
    switch hour {
    case 5..<12: String(localized: "Good morning")
    case 12..<17: String(localized: "Good afternoon")
    case 17..<22: String(localized: "Good evening")
    default: String(localized: "Good night")
    }
  }
}

/// The line under the title: what changed today, in one or two sentences.
/// The greeting itself stays in the toolbar title (`TodayGreeting`). Draws
/// nothing when there is no summary, rather than an empty gap.
struct TodayHeaderSection: View {
  let state: TodayState?

  var body: some View {
    if let summary = state?.summary {
      Text(verbatim: summary)
        .typography(.body)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
  }
}
