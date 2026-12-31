import SwiftUI

/// A value the server names, such as a policy stance. Never green or red:
/// those mean direction.
struct RegimeBadge: View {
  enum Tone: CaseIterable {
    case flat, info, warning
  }

  private let text: String
  private let tone: Tone

  /// `text` is shown as it is: the caller passes it already translated.
  init(_ text: String, tone: Tone) {
    self.text = text
    self.tone = tone
  }

  static func color(_ tone: Tone) -> Color {
    switch tone {
    case .flat: AppTheme.Colors.flat
    case .info: AppTheme.Colors.info
    case .warning: AppTheme.Colors.warning
    }
  }

  var body: some View {
    let color = Self.color(tone)
    Text(verbatim: text)
      .typography(.caption, weight: .semibold)
      .foregroundStyle(color)
      .padding(.horizontal, AppTheme.Spacing.sm)
      .padding(.vertical, 2)
      .background(color.opacity(0.12), in: .capsule)
  }
}
