import Foundation

// MARK: - Goal (single-select)

enum OnboardingGoal: String, CaseIterable, Identifiable, Codable {
  case trackEverything
  case seeWhereMoneyGoes
  case planLongTerm
  case saveSpendSmarter
  case getSeriousAboutPortfolio
  case justLooking

  var id: String { rawValue }

  var title: String {
    switch self {
    case .trackEverything: "Track everything in one place"
    case .seeWhereMoneyGoes: "See where my money actually goes"
    case .planLongTerm: "Plan for a long-term goal (retirement, house, FIRE)"
    case .saveSpendSmarter: "Save more, spend smarter"
    case .getSeriousAboutPortfolio: "Get serious about my portfolio"
    case .justLooking: "Honestly, just having a look"
    }
  }
}

// MARK: - Pain points (multi-select)

enum OnboardingPainPoint: String, CaseIterable, Identifiable, Codable {
  case scattered
  case mysterySpending
  case notOnTrack
  case spreadsheetChore
  case saveMoreVibe
  case overweight
  case forgetExpenses

  var id: String { rawValue }

  var title: String {
    switch self {
    case .scattered: "My investments are scattered across apps"
    case .mysterySpending: "I have no idea where my money goes"
    case .notOnTrack: "I can't tell if I'm actually on track"
    case .spreadsheetChore: "My spreadsheet is a chore"
    case .saveMoreVibe: "\"Save more\" is a vibe, not a plan"
    case .overweight: "I might be overweight in one stock"
    case .forgetExpenses: "I keep forgetting to log expenses"
    }
  }
}

// MARK: - Holding types (multi-select)

enum OnboardingHoldingType: String, CaseIterable, Identifiable, Codable {
  case indexFunds
  case individualStocks
  case dividendPayers
  case international
  case bonds
  case justFiguringOut

  var id: String { rawValue }

  var title: String {
    switch self {
    case .indexFunds: "Index funds & ETFs"
    case .individualStocks: "Individual stocks"
    case .dividendPayers: "Dividend payers"
    case .international: "International equities"
    case .bonds: "Bonds & treasuries"
    case .justFiguringOut: "Just figuring it out"
    }
  }
}

// MARK: - Spending leak categories (multi-select)

enum OnboardingSpendingLeak: String, CaseIterable, Identifiable, Codable {
  case dining
  case subscriptions
  case shopping
  case travel
  case transport
  case smallDailySpends

  var id: String { rawValue }

  var title: String {
    switch self {
    case .dining: "Dining & takeaway"
    case .subscriptions: "Subscriptions"
    case .shopping: "Shopping"
    case .travel: "Travel"
    case .transport: "Transport"
    case .smallDailySpends: "Small daily spends"
    }
  }

  /// Plain-text noun for inline mention in dynamic copy (the value reveal spending card).
  var inlineNoun: String {
    switch self {
    case .dining: "dining"
    case .subscriptions: "subscriptions"
    case .shopping: "shopping"
    case .travel: "travel"
    case .transport: "transport"
    case .smallDailySpends: "small daily spends"
    }
  }
}

// MARK: - Demo allocation (value reveal, share text)

/// The sample allocation built from the demo picks: symbols and equal weights only.
/// PRODUCT.md forbids invented figures and promises about returns, so this never
/// carries a price, a balance or a projected outcome.
enum OnboardingDemoAllocation {
  /// Equal weight per pick as a percentage label, e.g. "33.3%" for three picks.
  static func weightLabel(count: Int) -> String {
    guard count > 0 else { return "0%" }
    return String(format: "%.1f%%", 100.0 / Double(count))
  }

  /// Share text listing each pick with its weight, e.g.
  /// "My Norviq starter plan: VTI 33.3%, AAPL 33.3%, MSFT 33.3%."
  static func shareText(symbols: [String]) -> String {
    guard !symbols.isEmpty else { return "My Norviq starter plan." }
    let weight = weightLabel(count: symbols.count)
    let parts = symbols.map { "\($0) \(weight)" }.joined(separator: ", ")
    return "My Norviq starter plan: \(parts)."
  }
}

// MARK: - Answers container

struct OnboardingQuestionnaireAnswers: Equatable {
  var goal: OnboardingGoal?
  var painPoints: Set<OnboardingPainPoint> = []
  var holdings: Set<OnboardingHoldingType> = []
  var spendingLeaks: Set<OnboardingSpendingLeak> = []
  /// Demo-card ticker symbols selected on the demo build step.
  var demoPicks: [String] = []

  /// Inline copy fragment listing the leak categories the user picked, used on the value reveal.
  /// Returns "dining and subscriptions" for two picks, "dining, subscriptions and travel" for three, etc.
  var spendingLeaksInlinePhrase: String {
    let nouns = OnboardingSpendingLeak.allCases
      .filter { spendingLeaks.contains($0) }
      .map(\.inlineNoun)
    switch nouns.count {
    case 0: return ""
    case 1: return nouns[0]
    case 2: return "\(nouns[0]) and \(nouns[1])"
    default:
      let leading = nouns.dropLast().joined(separator: ", ")
      return "\(leading) and \(nouns.last ?? "")"
    }
  }
}
