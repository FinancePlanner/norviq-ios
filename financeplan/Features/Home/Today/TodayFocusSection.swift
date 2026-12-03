import SwiftUI

/// "Your focus today": up to three items from `TodayFocus`, each dismissible per
/// device. Draws nothing when there is nothing to focus on. `onOpen` hands the
/// item up; navigation is the page's job.
struct TodayFocusSection: View {
  let input: FocusInput
  /// "yyyy-MM-dd" in the user's calendar.
  let today: String
  /// The budget's currency, for the budget item's amounts.
  let budgetCurrency: String?
  let onOpen: (FocusItem) -> Void

  @State private var store = FocusDismissalStore()
  @State private var dismissedKeys: Set<String>?
  @State private var listHeight: CGFloat = 0
  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 56

  private var locale: Locale { MoneyFormatter.defaultLocale }

  private var items: [FocusItem] {
    TodayFocus.items(input, today: today, dismissed: dismissedKeys ?? store.dismissed())
  }

  static func isVisible(items: [FocusItem]) -> Bool { !items.isEmpty }

  var body: some View {
    let items = items
    if Self.isVisible(items: items) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Your focus today")
            .typography(.headline)
          Spacer()
          Text(verbatim: "\(items.count)")
            .typography(.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)

        // A List, because swipe actions only exist in one. It never scrolls itself.
        List {
          ForEach(items) { item in
            row(item)
              .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 8))
              .listRowBackground(Color.clear)
              .listRowSeparatorTint(AppTheme.Colors.separator)
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) { dismiss(item) } label: { Text("Dismiss") }
              }
          }
        }
        .listStyle(.plain)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(height: max(listHeight, rowHeight * CGFloat(items.count)))
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, height in
          listHeight = height
        }
        .clipShape(.rect(cornerRadius: AppTheme.Radius.card))
        .background(AppTheme.Colors.cardBackground, in: .rect(cornerRadius: AppTheme.Radius.card))
      }
      .accessibilityIdentifier("today.focus")
    }
  }

  private func row(_ item: FocusItem) -> some View {
    let text = FocusCopy.text(item, locale: locale, currency: budgetCurrency)
    return HStack(spacing: 0) {
      Button { onOpen(item) } label: {
        HStack {
          Text(verbatim: text)
            .typography(.body)
            .foregroundStyle(AppTheme.Colors.foreground)
            .multilineTextAlignment(.leading)
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tertiaryText)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)

      // The visible twin of the swipe: swipe is hard to find and to use with a switch.
      Button { dismiss(item) } label: {
        Image(systemName: "xmark")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .frame(width: 44, height: 44)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Dismiss: \(text)"))
    }
    .frame(minHeight: 44)
    .accessibilityAction(named: Text("Dismiss")) { dismiss(item) }
  }

  private func dismiss(_ item: FocusItem) {
    store.dismiss(item.key)
    withAnimation { dismissedKeys = store.dismissed() }
  }
}
