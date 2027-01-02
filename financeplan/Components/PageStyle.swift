import SwiftUI

// The pieces Wealth's segments, Plan and More are built from: the tab's name
// in the bar, sections and rows on the page itself, and one chevron. A card
// (`GlassCard`) is for a live answer, never for a plain list.

extension View {
  /// A tab's name at the leading edge of the bar, in the display face. The
  /// bar's own title is off, but still names the back button of what is pushed.
  func tabTitle(_ title: LocalizedStringResource) -> some View {
    navigationTitle(Text(title))
      .vigilInlineNavigationBar()
      .toolbar(removing: .title)
      .toolbar { TabTitleItem(title: title) }
  }

  /// Fills the bar with the page's own colour, so rows end under it at a clean
  /// edge and no band shows behind the title. For a tab without a control
  /// under its bar; Wealth's segment picker does the same there.
  func pageColoredBar() -> some View {
    safeAreaInset(edge: .top, spacing: 0) {
      Color.clear
        .frame(height: AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity)
        .background(AppTheme.Colors.pageBackground)
    }
  }
}

private struct TabTitleItem: ToolbarContent {
  let title: LocalizedStringResource

  var body: some ToolbarContent {
    if #available(iOS 26.0, *) {
      item.sharedBackgroundVisibility(.hidden)
    } else {
      item
    }
  }

  private var item: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      Text(title)
        .typography(.displayTitle)
        .fixedSize()
        .foregroundStyle(AppTheme.Colors.foreground)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("tab.title")
    }
  }
}

/// A titled section on the page, without a box.
struct PageSection<Content: View>: View {
  let title: LocalizedStringResource
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(title)
        .font(.headline)
        .foregroundStyle(AppTheme.Colors.foreground)
        .accessibilityAddTraits(.isHeader)
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The one disclosure mark for a row that opens something.
struct RowChevron: View {
  var body: some View {
    Image(systemName: "chevron.right")
      .font(.footnote.weight(.semibold))
      .foregroundStyle(AppTheme.Colors.tertiaryText)
      .accessibilityHidden(true)
  }
}

/// A heading that is also a choice: the current one as the heading, the
/// others behind it in a menu.
struct HeadingMenu<Value: Hashable, Options: View>: View {
  /// What is being chosen, for VoiceOver and the menu.
  let name: LocalizedStringKey
  let current: Text
  @Binding var selection: Value
  /// `Text`s with a `tag` each.
  @ViewBuilder let options: Options

  var body: some View {
    Menu {
      Picker(name, selection: $selection) { options }
    } label: {
      HeadingMenuLabel(current: current)
    }
    .accessibilityLabel(Text(name))
    .accessibilityValue(current)
  }
}

/// The current choice as a heading, for a menu that builds its own content.
struct HeadingMenuLabel: View {
  let current: Text

  var body: some View {
    HStack(spacing: AppTheme.Spacing.sm) {
      current
        .font(.headline)
        .multilineTextAlignment(.leading)
      Image(systemName: "chevron.up.chevron.down")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .accessibilityHidden(true)
    }
    .foregroundStyle(AppTheme.Colors.foreground)
    .frame(minHeight: 44)
    .contentShape(.rect)
  }
}
