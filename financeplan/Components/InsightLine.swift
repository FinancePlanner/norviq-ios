import SwiftUI

/// One sentence that says what the figures of a module show.
struct InsightLine: View {
  private let text: String

  /// `text` is shown as it is: the caller passes it already translated.
  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(verbatim: text)
      .typography(.nano)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .fixedSize(horizontal: false, vertical: true)
  }
}
