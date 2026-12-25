import Foundation
import StockPlanShared

/// The numbers of the tax profile form, as typed. Prefill and reading live
/// together because they only work as a pair.
struct TaxProfileNumberFields: Equatable {
  struct Values: Equatable {
    var estimatedIncome: Decimal
    var primaryRate: Decimal?
    var shortTermRate: Decimal?
    var longTermRate: Decimal?
    var remainingAllowance: Decimal?
    var shortLossCarryover: Decimal
    var longLossCarryover: Decimal
  }

  var estimatedIncome = ""
  var primaryRate = ""
  var shortTermRate = ""
  var longTermRate = ""
  var remainingAllowance = ""
  var shortLossCarryover = ""
  var longLossCarryover = ""

  init() {}

  init(profile: TaxProfileRequest?, locale: Locale = .current) {
    func text(_ value: Decimal?) -> String {
      value.map { MoneyInputParser.text(forDecimal: $0, locale: locale) } ?? ""
    }
    func percent(_ value: Decimal?) -> String {
      text(value.map { $0 * 100 })
    }
    estimatedIncome = text(profile?.estimatedTaxableIncome)
    primaryRate = percent(profile?.marginalIncomeTaxRate)
    shortTermRate = percent(profile?.shortTermCapitalGainsRate)
    longTermRate = percent(profile?.longTermCapitalGainsRate)
    remainingAllowance = text(profile?.remainingCapitalIncomeAllowance)
    shortLossCarryover = text(profile?.priorShortTermLossCarryover)
    longLossCarryover = text(profile?.priorLongTermLossCarryover)
  }

  /// What the form would save, or nil while a field holds something that cannot
  /// be saved. The rates are fractions: "28" is 0.28.
  func values(for jurisdiction: TaxJurisdiction, locale: Locale = .current) -> Values? {
    func amount(_ text: String) -> Decimal? { MoneyInputParser.decimal(text, locale: locale) }
    func percent(_ text: String) -> Decimal? { MoneyInputParser.decimalRate(text, locale: locale).map { $0 / 100 } }

    let allowance, shortLoss, longLoss: Decimal?
    do {
      allowance = try MoneyInputParser.optional(remainingAllowance, read: amount)
      shortLoss = try MoneyInputParser.optional(shortLossCarryover, read: amount)
      longLoss = try MoneyInputParser.optional(longLossCarryover, read: amount)
    } catch {
      return nil
    }
    guard let income = amount(estimatedIncome), (allowance ?? 0) >= 0 else { return nil }
    let primary = percent(primaryRate)
    let shortTerm = percent(shortTermRate)
    let longTerm = percent(longTermRate)
    switch jurisdiction {
    case .unitedStates: guard shortTerm != nil, longTerm != nil else { return nil }
    case .germany: break
    default: guard primary != nil else { return nil }
    }
    return Values(
      estimatedIncome: income,
      primaryRate: jurisdiction == .unitedStates ? nil : primary,
      shortTermRate: jurisdiction == .unitedStates ? shortTerm : nil,
      longTermRate: jurisdiction == .unitedStates ? longTerm : nil,
      remainingAllowance: jurisdiction == .germany ? allowance : nil,
      shortLossCarryover: shortLoss ?? 0,
      longLossCarryover: longLoss ?? 0
    )
  }
}
