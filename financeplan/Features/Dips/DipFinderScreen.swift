import StockPlanShared
import SwiftUI

/// The stocks you hold, by how far each close sits from an average, its
/// 52-week high or an earlier close. Opened from Wealth's Cadence segment; a
/// row opens the stock's page.
struct DipFinderScreen: View {
  /// The product name, the same in every language.
  nonisolated static let name = "Dip Finder"
  @State private var viewModel = DipFinderViewModel()
  @State private var reference = DipReference.sma200
  @State private var isRetrying = false
  @Environment(WealthNavigation.self) private var navigation

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
        VigilPageHeader(
          watch: .wealth,
          verbatimTitle: Self.name,
          verbatimSubtitle: DipListModel.text(
            "How far each of your stocks sits below its usual price, or its high.", MoneyFormatter.defaultLocale)
        )
        content
        Text(
          "Distances use closing prices, adjusted for splits. Dividends are not counted. A fall can have a good reason: check what changed at the company. Not financial advice."
        )
        .typography(.nano)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding()
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .vigilScreenBackground()
    .vigilNavigationTitle(Self.name)
    .vigilInlineNavigationBar()
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dips.screen")
    // Again on the way back from a stock: a quiet refresh.
    .task { await viewModel.load() }
    .refreshable { await viewModel.load() }
  }

  @ViewBuilder private var content: some View {
    if let list = viewModel.list {
      if viewModel.failed {
        Text("Could not refresh. Showing the last values.")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      let model = DipListModel(list: list, reference: reference, locale: MoneyFormatter.defaultLocale)
      if model.isEmpty {
        empty
      } else {
        DipReferencePicker(reference: $reference)
          .onChange(of: reference) {
            AccessibilityNotification.Announcement(model.summary).post()
          }
        DipFinderList(model: model)
      }
    } else if viewModel.failed {
      failure
    } else {
      ProgressView()
        .frame(maxWidth: .infinity, minHeight: 160)
        .accessibilityLabel(Text("Loading Dip Finder"))
    }
  }

  private var empty: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        Text("No holdings yet").typography(.small, weight: .semibold)
        Text("Add a position and it appears here. Its prices can take up to a day.")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
        Button("Open your holdings") { navigation.show(.portfolio) }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("dips.openHoldings")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dips.empty")
  }

  private var failure: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        Text("Couldn't load Dip Finder").typography(.small, weight: .semibold)
        Text("Try again in a moment.")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
        HStack(spacing: AppTheme.Spacing.md) {
          Button("Try again") {
            Task {
              isRetrying = true
              await viewModel.load()
              isRetrying = false
            }
          }
          .buttonStyle(.bordered)
          .disabled(isRetrying)
          .accessibilityIdentifier("dips.retry")
          if isRetrying { ProgressView() }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dips.error")
  }
}

/// "Compare with", and the eleven references behind it in three groups.
private struct DipReferencePicker: View {
  @Binding var reference: DipReference

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppTheme.Spacing.sm) { label; menu }
      VStack(alignment: .leading, spacing: 0) { label; menu }
    }
  }

  private var label: some View {
    Text("Compare with")
      .font(.subheadline)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      // The menu says it too.
      .accessibilityHidden(true)
  }

  private var menu: some View {
    Menu {
      group("Average price", [.sma200, .sma100, .sma50, .sma10])
      group("Highest price", [.high52w])
      group("Change over", [.d1, .w1, .m1, .m3, .m6, .y1])
    } label: {
      HeadingMenuLabel(current: Text(reference.title))
    }
    .accessibilityLabel(Text("Compare with"))
    .accessibilityValue(Text(reference.title))
    .accessibilityIdentifier("dips.reference")
  }

  /// A picker of its own: in a menu, one picker drops the titles of its
  /// sections, and "1 day" alone doesn't say what it compares.
  private func group(_ title: LocalizedStringKey, _ references: [DipReference]) -> some View {
    Section(title) {
      Picker(title, selection: $reference) {
        ForEach(references, id: \.self) { Text($0.title).tag($0) }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    }
  }
}

extension DipReference {
  nonisolated var title: LocalizedStringResource {
    switch self {
    case .sma200: "200-day average"
    case .sma100: "100-day average"
    case .sma50: "50-day average"
    case .sma10: "10-day average"
    case .high52w: "52-week high"
    case .d1: "1 day"
    case .w1: "1 week"
    case .m1: "1 month"
    case .m3: "3 months"
    case .m6: "6 months"
    case .y1: "1 year"
    }
  }
}
