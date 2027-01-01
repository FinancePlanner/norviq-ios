import SwiftUI

/// A few hub rows on a screen that is not a hub: one surface with hairlines,
/// never a card per row.
struct HubRowsCard: View {
  let rows: [HubRow]
  let userIsPro: Bool
  let onTap: (HubRow) -> Void
  @ScaledMetric(relativeTo: .body) private var iconWidth = HubRowButton.iconWidth

  var body: some View {
    GlassCard(padding: 0) {
      VStack(spacing: 0) {
        ForEach(rows) { row in
          if row.id != rows.first?.id {
            // Under the title, past the icon column.
            Divider().padding(.leading, AppTheme.Spacing.lg + iconWidth + AppTheme.Spacing.md)
          }
          HubRowButton(row: row, isLocked: row.tap(userIsPro: userIsPro) == .paywall) { onTap(row) }
            .buttonStyle(.plain)
            .padding(.horizontal, AppTheme.Spacing.lg)
            .padding(.vertical, AppTheme.Spacing.xs)
        }
      }
    }
  }
}
