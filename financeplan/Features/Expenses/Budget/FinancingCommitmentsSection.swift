import Factory
import Observation
import StockPlanShared
import SwiftUI

@MainActor
@Observable
private final class FinancingCommitmentsModel {
  nonisolated deinit {}

  var projections: [FinancingProjectionResponse] = []
  var didLoad = false
  private let service: any ExpensesServicing

  init(service: (any ExpensesServicing)? = nil) {
    self.service = service ?? Container.shared.expensesService()
  }

  func load() async {
    guard !didLoad else { return }
    didLoad = true
    projections = (try? await service.getFinancingProjections(from: Self.today, to: nil)) ?? []
  }

  private static var today: String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: Date())
  }
}

/// The next payments of financed purchases, as plain rows on Budget.
struct FinancingCommitmentsSection: View {
  let onPlanPurchase: () -> Void
  @State private var model = FinancingCommitmentsModel()

  private var upcoming: [FinancingProjectionResponse] {
    Array(model.projections.filter { $0.status != .cancelled && $0.status != .completed }.prefix(4))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      BudgetSectionHeader(title: "Commitments") {
        Button(action: onPlanPurchase) { Text("Add").budgetLinkArea() }
          .accessibilityLabel("Plan a purchase")
      }
      if upcoming.isEmpty {
        Text("No financed purchases are being tracked.")
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .padding(.vertical, 4)
      } else {
        ForEach(upcoming) { projection in
          row(projection)
          Divider()
        }
      }
    }
    .task { await model.load() }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("expenses.financingCommitments")
  }

  private func row(_ projection: FinancingProjectionResponse) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Payment \(projection.installmentNumber)")
          .typography(.small, weight: .medium)
          .foregroundStyle(AppTheme.Colors.foreground)
        Text(verbatim: projection.status == .matched
          ? String(localized: "Paid") : String(localized: "Due \(Self.dayText(projection.dueDate))"))
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      Spacer(minLength: 0)
      Text(verbatim: MoneyFormatter.string(projection.totalAmount, currencyCode: projection.currency))
        .typography(.small, weight: .medium)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(AppTheme.Colors.foreground)
    }
    .padding(.vertical, 8)
    .frame(minHeight: 54)
    .accessibilityElement(children: .combine)
  }

  /// "2026-12-15" as "Dec 15"; the server's text when it is not a date.
  static func dayText(_ raw: String, locale: Locale = MoneyFormatter.defaultLocale) -> String {
    let parts = raw.prefix(10).split(separator: "-").compactMap { Int($0) }
    let calendar = Calendar(identifier: .gregorian)
    guard parts.count == 3 else { return raw }
    let day = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
    guard day.isValidDate(in: calendar), let date = calendar.date(from: day) else { return raw }
    return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
  }
}
