import SwiftUI
import StockPlanShared

extension BudgetPillar {
  public var title: String {
    let locale = Self.appLocale
    if self == .fundamentals {
      return String(localized: LocalizedStringResource("pillar.fundamentals", defaultValue: "Fundamentals", locale: locale))
    }
    if self == .futureYou { return String(localized: LocalizedStringResource("Future You", locale: locale)) }
    if self == .fun { return String(localized: LocalizedStringResource("Fun", locale: locale)) }

    let pattern = "([a-z0-9])([A-Z])"
    let spaced = rawValue.replacingOccurrences(
      of: pattern,
      with: "$1 $2",
      options: .regularExpression
    )
    let words = spaced
      .replacingOccurrences(of: "[^A-Za-z0-9]+", with: " ", options: .regularExpression)
      .split(separator: " ")
      .map(String.init)
      .map { $0.capitalized }
    return words.joined(separator: " ")
  }

  public var subtitle: String {
    let locale = Self.appLocale
    if self == .fundamentals {
      return String(localized: LocalizedStringResource("Daily life and recurring essentials.", locale: locale))
    }
    if self == .futureYou {
      return String(localized: LocalizedStringResource("Investments and long-term goals.", locale: locale))
    }
    if self == .fun {
      return String(localized: LocalizedStringResource("Lifestyle, travel, and discretionary spending.", locale: locale))
    }
    return String(localized: LocalizedStringResource("Custom spending category.", locale: locale))
  }

  /// `String(localized:)` alone follows a new language only after a restart.
  private static var appLocale: Locale { Locale(identifier: AppLanguage.stored.localeIdentifier) }

  public var symbol: String {
    if self == .fundamentals { return "house" }
    if self == .futureYou { return "chart.line.uptrend.xyaxis" }
    if self == .fun { return "sparkles" }
    return "square.stack.3d.up"
  }

  public var defaultTargetShare: Double {
    if self == .fundamentals { return 0.50 }
    if self == .futureYou { return 0.20 }
    if self == .fun { return 0.30 }
    return 0
  }

  public func color(for scheme: ColorScheme) -> Color {
    if self == .fundamentals { return AppTheme.Colors.tint(for: scheme) }
    if self == .futureYou { return .indigo }
    if self == .fun { return AppTheme.Colors.secondaryTint(for: scheme) }

    let palette: [Color] = [.teal, .cyan, .mint, .orange, .pink, .brown, .blue]
    let hash = rawValue.unicodeScalars.reduce(0) { partial, scalar in
      partial &+ Int(scalar.value)
    }
    return palette[hash % palette.count]
  }
}

struct MonthlyBudgetSnapshot: Identifiable, Equatable {
  let id: UUID
  var monthStart: Date
  var netSalary: Double
  var targetShares: [BudgetPillar: Double]
  var items: [BudgetPlanItem]
  /// The budget's currency as the server stores it. Nil for a month built
  /// on the device that has not been saved yet.
  var currencyCode: String?

  init(
    id: UUID = UUID(),
    monthStart: Date,
    netSalary: Double,
    targetShares: [BudgetPillar: Double] = BudgetPillar.defaultShares,
    items: [BudgetPlanItem],
    currencyCode: String? = nil
  ) {
    self.id = id
    self.monthStart = monthStart
    self.netSalary = netSalary
    self.targetShares = targetShares
    self.items = items
    self.currencyCode = currencyCode
  }
}

struct BudgetPlanItem: Identifiable, Equatable {
  let id: UUID
  var title: String
  var plannedAmount: Double
  var pillar: BudgetPillar
  var categoryId: String?
  var categoryName: String?
  var splitMode: ExpenseSplitMode
  var userSharePercent: Double
  // Set on the web or by a budget reallocation. No form here shows them, but
  // saving an item replaces all of it, so they are kept to be sent back.
  var targetType: BudgetTargetType
  var incomePercentage: Double?
  var thresholdOverride: Double?
  var allocationKind: BudgetAllocationKind
  var reallocationEligible: Bool
  var destinationFinancialGoalId: String?
  var destinationPortfolioListId: String?

  init(
    id: UUID = UUID(),
    title: String,
    plannedAmount: Double,
    pillar: BudgetPillar,
    categoryId: String? = nil,
    categoryName: String? = nil,
    splitMode: ExpenseSplitMode = .personal,
    userSharePercent: Double = 100,
    targetType: BudgetTargetType = .fixed,
    incomePercentage: Double? = nil,
    thresholdOverride: Double? = nil,
    allocationKind: BudgetAllocationKind = .expense,
    reallocationEligible: Bool = false,
    destinationFinancialGoalId: String? = nil,
    destinationPortfolioListId: String? = nil
  ) {
    self.id = id
    self.title = title
    self.plannedAmount = plannedAmount
    self.pillar = pillar
    self.categoryId = categoryId
    self.categoryName = categoryName
    self.splitMode = splitMode
    self.userSharePercent = userSharePercent
    self.targetType = targetType
    self.incomePercentage = incomePercentage
    self.thresholdOverride = thresholdOverride
    self.allocationKind = allocationKind
    self.reallocationEligible = reallocationEligible
    self.destinationFinancialGoalId = destinationFinancialGoalId
    self.destinationPortfolioListId = destinationPortfolioListId
  }

  var isSubscription: Bool {
    categoryName?.lowercased() == "subscriptions"
  }

  /// The server stores salary times percentage for a percentage item and
  /// ignores the amount sent. When that would give another amount than this
  /// one, as after a reallocation or a new salary, the item becomes a fixed one.
  mutating func dropPercentageUnlessItGivesTheAmount(on netSalary: Double, within tolerance: Double) {
    guard targetType == .percentageIncome else { return }
    if let incomePercentage, abs(netSalary * incomePercentage / 100 - plannedAmount) <= tolerance { return }
    targetType = .fixed
    incomePercentage = nil
  }

  /// The whole item, as the backend needs it to create or replace one.
  func request(snapshotId: String) -> BudgetPlanItemRequest {
    BudgetPlanItemRequest(
      snapshotId: snapshotId,
      title: title,
      plannedAmount: plannedAmount,
      pillar: pillar,
      categoryId: categoryId,
      splitMode: splitMode,
      userSharePercent: userSharePercent,
      targetType: targetType,
      incomePercentage: incomePercentage,
      thresholdOverride: thresholdOverride,
      allocationKind: allocationKind,
      reallocationEligible: reallocationEligible,
      destinationFinancialGoalId: destinationFinancialGoalId,
      destinationPortfolioListId: destinationPortfolioListId
    )
  }
}

struct BudgetActivity: Identifiable, Equatable {
  let id: UUID
  var title: String
  var amount: Double
  var pillar: BudgetPillar
  var occurredOn: Date
  var linkedPlanItemID: UUID?
  var categoryId: String?
  var splitMode: ExpenseSplitMode
  var userSharePercent: Double
  var foreignAmount: Double?
  var foreignCurrency: String?
  var exchangeRate: Double?
  var notes: String?
  var receiptMetadata: ExpenseReceiptMetadata?

  init(
    id: UUID = UUID(),
    title: String,
    amount: Double,
    pillar: BudgetPillar,
    occurredOn: Date,
    linkedPlanItemID: UUID? = nil,
    categoryId: String? = nil,
    splitMode: ExpenseSplitMode = .personal,
    userSharePercent: Double = 100,
    foreignAmount: Double? = nil,
    foreignCurrency: String? = nil,
    exchangeRate: Double? = nil,
    notes: String? = nil,
    receiptMetadata: ExpenseReceiptMetadata? = nil
  ) {
    self.id = id
    self.title = title
    self.amount = amount
    self.pillar = pillar
    self.occurredOn = occurredOn
    self.linkedPlanItemID = linkedPlanItemID
    self.categoryId = categoryId
    self.splitMode = splitMode
    self.userSharePercent = userSharePercent
    self.foreignAmount = foreignAmount
    self.foreignCurrency = foreignCurrency
    self.exchangeRate = exchangeRate
    self.notes = notes
    self.receiptMetadata = receiptMetadata
  }
}

struct BudgetMonthSummary: Identifiable {
  var id: Date { monthStart }
  let monthStart: Date
  let planned: Double
  let actual: Double
  let salary: Double
  let myPlanned: Double
  let partnerPlanned: Double
  let myActual: Double
  let partnerActual: Double
  let pillarActuals: [BudgetPillar: Double]
  let pillarPlans: [BudgetPillar: Double]
  let myPillarActuals: [BudgetPillar: Double]
  let partnerPillarActuals: [BudgetPillar: Double]
  let myPillarPlans: [BudgetPillar: Double]
  let partnerPillarPlans: [BudgetPillar: Double]
  /// The month's budget currency. The report does not carry it, so whoever
  /// maps the report looks it up; nil prints " —" (see `MoneyFormatter`).
  let currencyCode: String?

  init(
    monthStart: Date,
    planned: Double,
    actual: Double,
    salary: Double,
    myPlanned: Double = 0,
    partnerPlanned: Double = 0,
    myActual: Double = 0,
    partnerActual: Double = 0,
    pillarActuals: [BudgetPillar: Double],
    pillarPlans: [BudgetPillar: Double],
    myPillarActuals: [BudgetPillar: Double] = [:],
    partnerPillarActuals: [BudgetPillar: Double] = [:],
    myPillarPlans: [BudgetPillar: Double] = [:],
    partnerPillarPlans: [BudgetPillar: Double] = [:],
    currencyCode: String? = nil
  ) {
    self.monthStart = monthStart
    self.planned = planned
    self.actual = actual
    self.salary = salary
    self.myPlanned = myPlanned
    self.partnerPlanned = partnerPlanned
    self.myActual = myActual
    self.partnerActual = partnerActual
    self.pillarActuals = pillarActuals
    self.pillarPlans = pillarPlans
    self.myPillarActuals = myPillarActuals
    self.partnerPillarActuals = partnerPillarActuals
    self.myPillarPlans = myPillarPlans
    self.partnerPillarPlans = partnerPillarPlans
    self.currencyCode = currencyCode
  }

  /// Counts the user's share of shared amounts, as Budget and Today do.
  var standing: BudgetStanding {
    BudgetStanding(budget: salary, planned: myPlanned, spent: myActual)
  }

  /// The partner has a part in this month's plan or spending.
  var involvesPartner: Bool {
    partnerPlanned != 0 || partnerActual != 0
  }

  var shortLabel: String {
    monthStart.formatted(.dateTime.month(.abbreviated))
  }

  var longLabel: String {
    monthStart.formatted(.dateTime.month(.wide).year())
  }

  var remainingAfterPlanning: Double {
    salary - planned
  }

  var remainingAfterSpending: Double {
    salary - actual
  }

  var partnerRemainingAfterSpending: Double {
    partnerPlanned - partnerActual
  }
}

struct BudgetMonthChartPoint: Identifiable {
  let monthStart: Date
  let label: String
  let actual: Double

  var id: Date { monthStart }
}

struct BudgetYearSummary: Identifiable {
  let year: Int
  let planned: Double
  let actual: Double
  let salary: Double
  let myPlanned: Double
  let partnerPlanned: Double
  let myActual: Double
  let partnerActual: Double

  init(
    year: Int,
    planned: Double,
    actual: Double,
    salary: Double,
    myPlanned: Double = 0,
    partnerPlanned: Double = 0,
    myActual: Double = 0,
    partnerActual: Double = 0
  ) {
    self.year = year
    self.planned = planned
    self.actual = actual
    self.salary = salary
    self.myPlanned = myPlanned
    self.partnerPlanned = partnerPlanned
    self.myActual = myActual
    self.partnerActual = partnerActual
  }

  var id: Int { year }

  var remainingAfterSpending: Double {
    salary - actual
  }
}

struct PillarPlanningSummary: Identifiable {
  let pillar: BudgetPillar
  let targetAmount: Double
  let plannedAmount: Double
  let actualAmount: Double
  let unplannedActualAmount: Double

  var id: BudgetPillar { pillar }

  var availableToPlan: Double {
    targetAmount - plannedAmount
  }

  var varianceToTarget: Double {
    targetAmount - actualAmount
  }
}

struct BudgetPlanItemDraft: Identifiable, Sendable {
  let id = UUID()
  var itemID: UUID?
  var placeholderItemID: UUID?
  var title: String
  var plannedAmount: Double
  var pillar: BudgetPillar
  var categoryId: String?
  var splitMode: ExpenseSplitMode
  var userSharePercent: Double

  init(
    itemID: UUID? = nil,
    placeholderItemID: UUID? = nil,
    title: String,
    plannedAmount: Double,
    pillar: BudgetPillar,
    categoryId: String? = nil,
    splitMode: ExpenseSplitMode = .personal,
    userSharePercent: Double = 100
  ) {
    self.itemID = itemID
    self.placeholderItemID = placeholderItemID
    self.title = title
    self.plannedAmount = plannedAmount
    self.pillar = pillar
    self.categoryId = categoryId
    self.splitMode = splitMode
    self.userSharePercent = userSharePercent
  }
}

struct BudgetActivityDraft: Sendable {
  var title: String
  var amount: Double
  var pillar: BudgetPillar
  var occurredOn: Date
  var linkedPlanItemID: UUID?
  var categoryId: String?
  var splitMode: ExpenseSplitMode
  var userSharePercent: Double
  var foreignAmount: Double?
  var foreignCurrency: String?
  var exchangeRate: Double?
  var notes: String?
  var receiptMetadata: ExpenseReceiptMetadata?

  init(
    title: String,
    amount: Double,
    pillar: BudgetPillar,
    occurredOn: Date,
    linkedPlanItemID: UUID? = nil,
    categoryId: String? = nil,
    splitMode: ExpenseSplitMode = .personal,
    userSharePercent: Double = 100,
    foreignAmount: Double? = nil,
    foreignCurrency: String? = nil,
    exchangeRate: Double? = nil,
    notes: String? = nil,
    receiptMetadata: ExpenseReceiptMetadata? = nil
  ) {
    self.title = title
    self.amount = amount
    self.pillar = pillar
    self.occurredOn = occurredOn
    self.linkedPlanItemID = linkedPlanItemID
    self.categoryId = categoryId
    self.splitMode = splitMode
    self.userSharePercent = userSharePercent
    self.foreignAmount = foreignAmount
    self.foreignCurrency = foreignCurrency
    self.exchangeRate = exchangeRate
    self.notes = notes
    self.receiptMetadata = receiptMetadata
  }

  /// The server replaces the whole expense, so an edit has to send back what
  /// the form does not show. The amount is the foreign amount times the rate:
  /// with another amount, the foreign one follows at the same rate.
  func keepingHiddenFields(of original: BudgetActivity) -> BudgetActivityDraft {
    var draft = self
    draft.notes = notes ?? original.notes
    draft.receiptMetadata = receiptMetadata ?? original.receiptMetadata
    if foreignAmount == nil, let foreign = original.foreignAmount, let rate = original.exchangeRate, rate > 0 {
      draft.foreignAmount = amount == original.amount ? foreign : amount / rate
      draft.foreignCurrency = original.foreignCurrency
      draft.exchangeRate = rate
    }
    return draft
  }
}

extension BudgetPillar {
  static var standardPillars: [BudgetPillar] {
    BudgetPillar.allCases
  }

  static func sortedForDisplay<S: Sequence>(_ pillars: S) -> [BudgetPillar] where S.Element == BudgetPillar {
    Array(Set(pillars)).sorted { lhs, rhs in
      let lhsRank = sortRank(lhs)
      let rhsRank = sortRank(rhs)
      if lhsRank == rhsRank {
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
      }
      return lhsRank < rhsRank
    }
  }

  private static func sortRank(_ pillar: BudgetPillar) -> Int {
    if pillar == .fundamentals { return 0 }
    if pillar == .futureYou { return 1 }
    if pillar == .fun { return 2 }
    return 3
  }

  static var defaultShares: [BudgetPillar: Double] {
    Dictionary(uniqueKeysWithValues: BudgetPillar.standardPillars.map { ($0, $0.defaultTargetShare) })
  }
}

extension ExpenseSplitMode {
  /// The user's part of an amount: all of a personal one.
  func myPart(of amount: Double, percent: Double) -> Double {
    switch self {
    case .personal: amount
    case .shared: amount * (percent / 100)
    }
  }
}

extension BudgetActivity {
  var myAmount: Double { splitMode.myPart(of: amount, percent: userSharePercent) }
}

extension BudgetPlanItem {
  var myPlannedAmount: Double { splitMode.myPart(of: plannedAmount, percent: userSharePercent) }

  /// An expense belongs to the item it is linked to, or without a link to one
  /// of the same pillar and name.
  func covers(_ activity: BudgetActivity) -> Bool {
    if let linkedPlanItemID = activity.linkedPlanItemID { return linkedPlanItemID == id }
    return activity.pillar == pillar && activity.title.normalizedBudgetKey == title.normalizedBudgetKey
  }
}
