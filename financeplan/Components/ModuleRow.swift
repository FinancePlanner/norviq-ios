import SwiftUI

/// Two modules: side by side at one height in regular width, one above the
/// other in compact. It reads the size class and not the device, so a narrow
/// iPad window gets one column.
struct ModuleRow<Leading: View, Trailing: View>: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  private let leading: Leading
  private let trailing: Trailing

  init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
    self.leading = leading()
    self.trailing = trailing()
  }

  var body: some View {
    let isWide = horizontalSizeClass == .regular
    let layout = isWide
      ? AnyLayout(HStackLayout(alignment: .top, spacing: AppTheme.Spacing.lg))
      : AnyLayout(VStackLayout(spacing: AppTheme.Spacing.md))
    layout {
      leading.frame(maxWidth: .infinity)
      trailing.frame(maxWidth: .infinity)
    }
    .environment(\.moduleFillsHeight, isWide)
    .fixedSize(horizontal: false, vertical: true)
  }
}

extension EnvironmentValues {
  /// True for modules that share a row: the shorter one grows to the height of
  /// the other, and the source lines end level.
  @Entry var moduleFillsHeight = false
}
