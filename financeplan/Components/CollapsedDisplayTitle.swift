import SwiftUI
import UIKit

extension View {
  /// Sets a large navigation title in the display face once it has collapsed
  /// into the bar. Attach inside the `NavigationStack`, next to
  /// `navigationTitle` with the same text, which stays the accessible title and
  /// the back button's label.
  ///
  /// A `ToolbarItem(placement: .title)` is not an option: on iOS 26 it also shows
  /// above the expanded title, so the text appears twice.
  @ViewBuilder
  func collapsedDisplayTitle(_ title: String) -> some View {
    if #available(iOS 26, *) {
      background { CollapsedDisplayTitle(title: title).accessibilityHidden(true) }
    } else {
      self
    }
  }
}

/// SwiftUI has no font for the collapsed title, so this reaches the screen's
/// `navigationItem` through a child controller.
@available(iOS 26, *)
private struct CollapsedDisplayTitle: UIViewControllerRepresentable {
  let title: String
  /// Read so that a new text size updates the font.
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  func makeUIViewController(context _: Context) -> CollapsedDisplayTitleController {
    CollapsedDisplayTitleController()
  }

  func updateUIViewController(_ controller: CollapsedDisplayTitleController, context _: Context) {
    controller.setTitle(title, dynamicTypeSize: dynamicTypeSize)
  }
}

@available(iOS 26, *)
final class CollapsedDisplayTitleController: UIViewController {
  nonisolated deinit {}

  private var attributedTitle: AttributedString?

  /// The bar does not grow with the text, so the title stops at xxxLarge.
  func setTitle(_ title: String, dynamicTypeSize: DynamicTypeSize) {
    let size = UIContentSizeCategory(min(dynamicTypeSize, .xxxLarge))
    var text = AttributedString(title)
    text.uiKit.font = TypographyStyle(.inlineDisplayTitle)
      .uiFont(compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    text.uiKit.foregroundColor = AppTheme.Colors.uiForeground
    attributedTitle = text
    apply()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    apply()
  }

  override func didMove(toParent parent: UIViewController?) {
    super.didMove(toParent: parent)
    apply()
  }

  /// The screen is the ancestor that sits directly in the navigation controller.
  private func apply() {
    var screen = parent
    while let current = screen, !(current.parent is UINavigationController) { screen = current.parent }
    screen?.navigationItem.attributedTitle = attributedTitle
  }
}
