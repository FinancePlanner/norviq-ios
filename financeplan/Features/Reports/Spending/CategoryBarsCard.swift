import SwiftUI

/// What the month's spending went to. Touching a bar says how many entries it
/// has and how much of its plan it is.
struct CategoryBarsCard: View {
  let month: BudgetMonthSummary
  /// Nil when the month's expenses could not be loaded.
  let categories: [CategorySpending]?
  let isLoading: Bool
  /// Nil without a partner, or when nothing was shared.
  let shared: SharedSpending?
  /// Nil when the partner has no name yet.
  let partnerName: String?
  @State private var selectedID: String?

  private var rows: [CategorySpending] { categories ?? CategorySpending.pillars(of: month) }
  private var shareTitle: String { String(localized: "Where it went") + ", " + month.longLabel }
  /// Nil again when a reload no longer has it.
  private var selected: CategorySpending? { rows.first { $0.id == selectedID } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      BudgetSectionHeader(title: "Where it went") {
        if !rows.isEmpty, !isWaiting {
          ShareableChartButton(
            title: shareTitle, height: CGFloat(120 + rows.count * 60)
          ) {
            VStack(spacing: 0) { ForEach(rows) { bar($0) } }
          }
        }
      }
      if isWaiting {
        ProgressView().frame(maxWidth: .infinity, minHeight: 88)
      } else if rows.isEmpty {
        Text("No spending yet")
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      } else {
        hint
          .typography(.caption)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .padding(.bottom, 6)
          .accessibilityHidden(true)
        ForEach(rows) { row in
          Button {
            withAnimation(AppMotion.state) { selectedID = selectedID == row.id ? nil : row.id }
          } label: {
            bar(row)
              .frame(minHeight: 44)
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .opacity(selected == nil || selected == row ? 1 : 0.55)
          .accessibilityLabel(Text(verbatim: spoken(row)))
          .accessibilityAddTraits(selected == row ? .isSelected : [])
        }
      }
      if let shared {
        Divider().padding(.top, 10)
        sharedRow(shared).padding(.top, 12)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("reports.spendingChart")
  }

  /// The pillar totals are for when the expenses did not come, not for before.
  private var isWaiting: Bool { categories == nil && isLoading }

  @ViewBuilder private var hint: some View {
    if let selected {
      Text(verbatim: "\(selected.title): \(Self.detail(selected, currencyCode: month.currencyCode))")
    } else {
      Text("Tap a bar for its plan")
    }
  }

  private func bar(_ row: CategorySpending) -> some View {
    VStack(spacing: 6) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          title(row)
          Spacer(minLength: 0)
          amounts(row)
        }
        VStack(alignment: .leading, spacing: 2) {
          title(row)
          amounts(row).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      // The longest bar is the largest category, so that small ones can be seen.
      ProgressBar(
        value: row.amount, total: rows.first?.amount ?? 0, color: AppTheme.Colors.secondaryText, height: 8,
        showPattern: false
      )
      .accessibilityHidden(true)
    }
    .padding(.vertical, 8)
  }

  private func title(_ row: CategorySpending) -> some View {
    Text(verbatim: row.title)
      .typography(.small, weight: .medium)
      .foregroundStyle(AppTheme.Colors.foreground)
      .multilineTextAlignment(.leading)
  }

  private func amounts(_ row: CategorySpending) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      if let share = share(row) {
        Text(verbatim: share)
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      Text(verbatim: money(row.amount))
        .typography(.small, weight: .medium)
        .foregroundStyle(AppTheme.Colors.foreground)
    }
    .monospacedDigit()
    .lineLimit(1)
  }

  private func sharedRow(_ shared: SharedSpending) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "person.2")
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text("Shared with \(partnerName ?? String(localized: "your partner"))")
          .typography(.small, weight: .medium)
          .foregroundStyle(AppTheme.Colors.foreground)
        Text("your part \(money(shared.mine))")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      Spacer(minLength: 0)
      Text(verbatim: money(shared.total))
        .typography(.small, weight: .medium)
        .foregroundStyle(AppTheme.Colors.foreground)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .layoutPriority(1)
    }
    .monospacedDigit()
    .accessibilityElement(children: .combine)
  }

  private func share(_ row: CategorySpending) -> String? {
    row.amount > 0 ? BudgetStanding.shareText(row.amount, of: month.standing.spent) : nil
  }

  private func spoken(_ row: CategorySpending) -> String {
    [row.title, money(row.amount), share(row), Self.detail(row, currencyCode: month.currencyCode)].compactMap(\.self).joined(separator: ", ")
  }

  private func money(_ value: Double) -> String {
    MoneyFormatter.string(value, currencyCode: month.currencyCode)
  }

  /// "2 entries, 46% of plan", with what no planned item covers after it.
  static func detail(_ row: CategorySpending, currencyCode: String?) -> String {
    var parts: [String] = []
    if let entries = row.entries {
      parts.append(entries == 1 ? String(localized: "1 entry") : String(localized: "\(entries) entries"))
    }
    if let planned = row.planned, let share = BudgetStanding.shareText(row.covered, of: planned) {
      parts.append(String(localized: "\(share) of plan"))
      let rest = row.amount - row.covered
      if rest >= 0.005 {
        let amount = MoneyFormatter.string(rest, currencyCode: currencyCode)
        parts.append(String(localized: "\(amount) not in plan"))
      }
    } else {
      parts.append(String(localized: "not in plan"))
    }
    return parts.joined(separator: ", ")
  }
}
