import SwiftUI

extension View {
  /// Command Center canvas — mesh blooms on Vigil, flat page bg on Classic.
  func vigilScreenBackground(animated: Bool = false) -> some View {
    background {
      MeshGradientBackground(animatesOnAppear: animated)
    }
  }

  /// Attach to each tab's root. Content that scrolls under the bars is cut off
  /// at an edge there instead of showing through behind titles and buttons.
  /// iOS 26 and later; below that the navigation bar is opaque.
  @ViewBuilder
  func vigilScrollEdges() -> some View {
    if #available(iOS 26, *) {
      scrollEdgeEffectStyle(.hard, for: .vertical)
    } else {
      self
    }
  }

  /// List screens: hide system chrome, use Vigil card rows when active.
  func vigilListChrome() -> some View {
    modifier(VigilListChromeModifier())
  }

  /// For a `VigilPageHeader` in a grouped list. The list rounds the corners of
  /// a section's row, which cuts into text nearer to the top or bottom than this.
  func vigilHeaderRowInsets() -> some View {
    listRowInsets(EdgeInsets(top: 20, leading: 0, bottom: 20, trailing: 0))
  }

  /// Inline nav title suppressed under Vigil when using in-content `VigilPageHeader`.
  func vigilNavigationTitle(_ title: LocalizedStringKey) -> some View {
    navigationTitle("")
  }

  func vigilNavigationTitle(_ title: String) -> some View {
    navigationTitle(VigilNavigationTitle.display(title))
  }

  func vigilInlineNavigationBar() -> some View {
    navigationBarTitleDisplayMode(.inline)
  }
}

private struct VigilListChromeModifier: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    content
      .listStyle(.insetGrouped)
      .scrollContentBackground(.hidden)
      .background(AppTheme.Colors.pageBackground(for: scheme).ignoresSafeArea())
  }
}

