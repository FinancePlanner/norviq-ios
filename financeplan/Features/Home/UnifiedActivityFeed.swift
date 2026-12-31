import StockPlanShared
import SwiftUI

enum FinancialHealthCardTone: Equatable {
  case success
  case warning
  case critical
  case neutral
}

struct FinancialHealthCardState: Equatable {
  let scoreText: String
  let summaryText: String
  let tone: FinancialHealthCardTone
  let ringProgress: Double

  init(
    health: DashboardFinancialHealthDTO?,
    isLoading: Bool,
    isUnavailable: Bool
  ) {
    if isLoading {
      self.scoreText = "--"
      self.summaryText = "--/100"
      self.tone = .neutral
      self.ringProgress = 0
      return
    }

    if isUnavailable || health == nil {
      self.scoreText = "--"
      self.summaryText = "--/100 - Unavailable"
      self.tone = .neutral
      self.ringProgress = 0
      return
    }

    guard let health else {
      self.scoreText = "--"
      self.summaryText = "--/100 - Unavailable"
      self.tone = .neutral
      self.ringProgress = 0
      return
    }

    self.scoreText = "\(health.score)"
    self.summaryText = "\(health.score)/\(health.maxScore) - \(Self.statusTitle(health.status))"
    self.ringProgress = health.maxScore > 0
      ? min(max(Double(health.score) / Double(health.maxScore), 0), 1)
      : 0

    switch health.status {
    case .healthy, .excellent:
      self.tone = .success
    case .needsAttention:
      self.tone = .warning
    case .atRisk:
      self.tone = .critical
    }
  }

  private static func statusTitle(_ status: FinancialHealthStatus) -> String {
    switch status {
    case .atRisk:
      "At Risk"
    case .needsAttention:
      "Needs Attention"
    case .healthy:
      "Healthy"
    case .excellent:
      "Excellent"
    }
  }
}

struct UnifiedActivityFeed: View {
  let viewModel: ActivityViewModel
  let recentExpenses: [BudgetActivity]
  let financialHealth: DashboardFinancialHealthDTO?
  let isFinancialHealthLoading: Bool
  let financialHealthUnavailable: Bool
  /// The portfolio's base currency, for holding activity.
  var portfolioCurrencyCode: String? = nil
  /// The budget's currency, for expense activity.
  var spendingCurrencyCode: String? = nil
  /// The currency of one expense in recent spend, which can be of any month.
  var expenseCurrencyCode: (BudgetActivity) -> String? = { _ in nil }
  /// Rows shown; nil shows every loaded activity (the existing behaviour).
  var limit: Int?
  /// Today's "Recent activity" title, with a "See all" action when this is set.
  var onSeeAll: (() -> Void)?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// An activity's amount in the currency its kind of data is kept in:
  /// expenses in the budget's, holdings in the portfolio's base. The feed
  /// carries no currency of its own, so an unknown one prints " —".
  static func amountText(
    for activity: UserActivityResponse,
    portfolioCurrencyCode: String?,
    spendingCurrencyCode: String?,
    locale: Locale = MoneyFormatter.defaultLocale
  ) -> String? {
    guard let amount = activity.amount else { return nil }
    switch activity.type {
    case .expenseRecorded, .expenseUpdated:
      // The server sends the size of an expense; the feed shows where it went.
      return MoneyFormatter.signed(-abs(amount), currencyCode: spendingCurrencyCode, locale: locale)
    case .stockAdded, .stockUpdated, .newsViewed:
      return MoneyFormatter.signed(amount, currencyCode: portfolioCurrencyCode, locale: locale)
    }
  }

  /// At the largest text sizes the amount goes below the title: beside it, a
  /// figure would break in the middle.
  private var rowLayout: AnyLayout {
    dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(spacing: 16))
  }

  private static func dateTimeText(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened).locale(MoneyFormatter.defaultLocale)
    )
  }

  private static func dayText(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(MoneyFormatter.defaultLocale))
  }

  private var financialHealthCardState: FinancialHealthCardState {
    FinancialHealthCardState(
      health: financialHealth,
      isLoading: isFinancialHealthLoading,
      isUnavailable: financialHealthUnavailable
    )
  }

  private var healthTint: Color {
    switch financialHealthCardState.tone {
    case .success:
      AppTheme.Colors.success
    case .warning:
      .orange
    case .critical:
      AppTheme.Colors.danger
    case .neutral:
      .secondary
    }
  }

  /// Recent spend and the health ring belong to the full feed only; Today's
  /// limited "Recent activity" shows the rows and nothing else.
  static func showsExtras(limit: Int?) -> Bool { limit == nil }

  /// What the rows area shows. A failed load is an error with a retry, never
  /// the empty state; rows already loaded stay up.
  enum RowsState: Equatable { case loading, failed, empty, rows }

  static func rowsState(isLoading: Bool, hasActivities: Bool, errorMessage: String?) -> RowsState {
    if hasActivities { return .rows }
    if isLoading { return .loading }
    return errorMessage == nil ? .empty : .failed
  }

  private var visibleActivities: [UserActivityResponse] {
    guard let limit else { return viewModel.activities }
    return Array(viewModel.activities.prefix(max(limit, 0)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // The full feed is a screen of its own, titled in the navigation bar.
      if limit != nil {
        HStack {
          Text("Recent activity")
            .typography(.headline)
            .accessibilityAddTraits(.isHeader)
          Spacer()
          if let onSeeAll {
            Button(action: onSeeAll) {
              Text("See all")
                .typography(.small, weight: .semibold)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.Colors.tint)
            .accessibilityIdentifier("today.activity.seeAll")
          }
        }
      }

      VStack(spacing: 0) {
        let state = Self.rowsState(
          isLoading: viewModel.isLoading, hasActivities: !viewModel.activities.isEmpty,
          errorMessage: viewModel.errorMessage)
        if state == .loading {
          ProgressView()
            .padding()
            .frame(maxWidth: .infinity, minHeight: 160)
        } else if state == .failed {
          ErrorRetryView(message: String(localized: "Activity could not be loaded.")) {
            Task { await viewModel.loadActivities() }
          }
          .frame(maxWidth: .infinity, minHeight: 160)
        } else if state == .empty {
          Text("No recent activity")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: .infinity, minHeight: 160)
        } else {
          ForEach(visibleActivities) { activity in
            HStack(spacing: 16) {
              Circle()
                .fill(activity.isGrowth ? AppTheme.Colors.gain.opacity(0.2) : AppTheme.Colors.loss.opacity(0.2))
                .frame(width: 44, height: 44)
                .overlay(
                  Image(systemName: activity.symbol)
                    .foregroundStyle(activity.isGrowth ? AppTheme.Colors.gain : AppTheme.Colors.loss)
                    .font(.title3)
                    .accessibilityHidden(true)
                )

              rowLayout {
                VStack(alignment: .leading, spacing: 4) {
                  Text(activity.title)
                    .font(.headline)
                  Text(activity.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                  if let amountText = Self.amountText(
                    for: activity,
                    portfolioCurrencyCode: portfolioCurrencyCode,
                    spendingCurrencyCode: spendingCurrencyCode
                  ) {
                    Text(verbatim: amountText)
                      .font(.headline)
                      .monospacedDigit()
                      .lineLimit(1)
                      .minimumScaleFactor(0.75)
                      .foregroundStyle(activity.isGrowth ? AppTheme.Colors.gain : AppTheme.Colors.loss)
                  }
                  Text(verbatim: Self.dateTimeText(activity.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
            }
            .padding(.vertical, 12)

            if activity.id != visibleActivities.last?.id {
              Divider()
                .padding(.leading, 60)
            }
          }
        }
      }

      if Self.showsExtras(limit: limit), !recentExpenses.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Recent spend")
            .font(.headline)

          ForEach(recentExpenses.prefix(3)) { activity in
            HStack(spacing: 10) {
              Image(systemName: activity.pillar.symbol)
                .foregroundStyle(activity.pillar.color(for: .dark))
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                  .font(.subheadline.weight(.semibold))
                Text(verbatim: Self.dayText(activity.occurredOn))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Text(verbatim: MoneyFormatter.signed(-abs(activity.amount), currencyCode: expenseCurrencyCode(activity)))
                .font(.subheadline.weight(.semibold))
            }
            if activity.id != recentExpenses.prefix(3).last?.id {
              Divider()
            }
          }
        }
      }

      if Self.showsExtras(limit: limit) {
        HStack(spacing: 16) {
          ZStack {
            Circle()
              .stroke(Color.gray.opacity(0.2), lineWidth: 6)
            Circle()
              .trim(from: 0, to: financialHealthCardState.ringProgress)
              .stroke(healthTint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
              .rotationEffect(.degrees(-90))
              .animation(reduceMotion ? nil : AppMotion.dataReveal, value: financialHealthCardState.ringProgress)
            Text(financialHealthCardState.scoreText)
              .font(.headline)
          }
          .frame(width: 50, height: 50)
  
          VStack(alignment: .leading, spacing: 4) {
            Text(financialHealthCardState.summaryText)
              .font(.headline)
              .foregroundStyle(healthTint)
            Text("Financial Health")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          Spacer()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .redacted(reason: isFinancialHealthLoading ? .placeholder : [])
        .scaleEffect(reduceMotion ? 1 : isFinancialHealthLoading ? 0.99 : 1)
        .opacity(isFinancialHealthLoading ? 0.9 : 1)
        .appAnimation(AppMotion.state, value: isFinancialHealthLoading)
      }
    }
  }
}

extension UnifiedActivityFeed {
  /// Today's "Recent activity": the first `limit` rows, without recent spend or
  /// the health ring, which the limited feed never shows.
  init(
    limit: Int, viewModel: ActivityViewModel, portfolioCurrencyCode: String?, spendingCurrencyCode: String?,
    onSeeAll: (() -> Void)?
  ) {
    self.init(
      viewModel: viewModel, recentExpenses: [], financialHealth: nil, isFinancialHealthLoading: false,
      financialHealthUnavailable: false, portfolioCurrencyCode: portfolioCurrencyCode,
      spendingCurrencyCode: spendingCurrencyCode, limit: limit, onSeeAll: onSeeAll)
  }
}
