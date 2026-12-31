import SwiftUI

/// A labelled figure: label, value, then a change or a caption (DS 2.0 P2b).
/// It sits on its own solid tile, or bare (`.plain`) inside a card.
///
/// Tone colours the value only. Direction is never carried by the colour
/// alone, so a signed value or an arrow belongs in `value` itself. A change
/// brings its own arrow, colour and basis, and replaces the caption.
struct MetricTile: View {
  enum Tone {
    case neutral, gain, loss, warning
  }

  /// `regular` is the 24pt headline figure. `compact` is the ~17pt numeric
  /// style for rows of three or more tiles, where a full money string such as
  /// "48 432,05 US$" must fit in about 80pt without shrinking below legibility.
  enum ValueStyle {
    case regular, compact
  }

  /// `raised` is a tile with its own background and padding. `plain` has
  /// neither, for a strip of figures inside a card that already has both. It
  /// sets its own type sizes, so `valueStyle` does not apply to it. Its labels
  /// wrap. A long value shrinks, and is truncated only if it still does not fit
  /// at the smallest scale (`valueScale`).
  enum Surface {
    case raised, plain
  }

  /// The line under the value: what is drawn and what VoiceOver says.
  nonisolated struct SupportingText: Equatable {
    let text: String
    let accessibilityLabel: String
  }

  nonisolated static func supportingText(change: DeltaText.Model?, caption: String?) -> SupportingText? {
    if let change {
      return SupportingText(text: change.text, accessibilityLabel: change.accessibilityLabel)
    }
    return caption.map { SupportingText(text: $0, accessibilityLabel: $0) }
  }

  let label: LocalizedStringKey
  let value: String
  /// Shown verbatim: the caller passes it already formatted or localized.
  let caption: String?
  let tone: Tone
  let valueStyle: ValueStyle
  let surface: Surface
  let change: DeltaText.Model?

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  init(
    _ label: LocalizedStringKey,
    value: String,
    caption: String? = nil,
    tone: Tone = .neutral,
    valueStyle: ValueStyle = .regular,
    surface: Surface = .raised,
    change: DeltaText.Model? = nil
  ) {
    self.label = label
    self.value = value
    self.caption = caption
    self.tone = tone
    self.valueStyle = valueStyle
    self.surface = surface
    self.change = change
  }

  private var valueTypography: Typography {
    switch valueStyle {
    case .regular: .metricNumber
    case .compact: .numeric
    }
  }

  private var valueColor: Color {
    switch tone {
    case .neutral: AppTheme.Colors.foreground
    case .gain: AppTheme.Colors.gain
    case .loss: AppTheme.Colors.loss
    case .warning: AppTheme.Colors.warning
    }
  }

  private var labelLineLimit: Int? {
    surface == .plain ? nil : 2
  }

  /// How far a long value may shrink: a figure is never broken across lines.
  static func valueScale(surface: Surface, isAccessibilitySize: Bool) -> CGFloat {
    surface == .raised ? 0.6 : isAccessibilitySize ? 0.4 : 0.55
  }

  private func changeColor(_ tone: DeltaText.Tone) -> Color {
    switch tone {
    case .gain: AppTheme.Colors.gain
    case .loss: AppTheme.Colors.loss
    case .flat: AppTheme.Colors.flat
    }
  }

  var body: some View {
    switch surface {
    case .raised:
      figures
        .padding(AppTheme.Spacing.md)
        .background(
          AppTheme.Colors.elevatedCardBackground,
          in: RoundedRectangle(cornerRadius: AppTheme.Radius.control)
        )
        .accessibilityElement(children: .combine)
    case .plain:
      figures
        .accessibilityElement(children: .combine)
    }
  }

  private var figures: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(label)
        .typography(surface == .plain ? .caption : .label)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .lineLimit(labelLineLimit)
      Text(verbatim: value)
        .typography(
          surface == .plain ? .numeric : valueTypography,
          weight: surface == .plain ? .semibold : nil
        )
        .monospacedDigit()
        .foregroundStyle(valueColor)
        .lineLimit(1)
        .minimumScaleFactor(Self.valueScale(surface: surface, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize))
      if let supporting = Self.supportingText(change: change, caption: caption) {
        if let change {
          Text(verbatim: supporting.text)
            .typography(.caption, weight: surface == .plain ? .semibold : nil)
            .monospacedDigit()
            .foregroundStyle(changeColor(change.tone))
            .accessibilityLabel(supporting.accessibilityLabel)
        } else {
          Text(verbatim: supporting.text)
            .typography(.caption)
            .foregroundStyle(surface == .plain ? AppTheme.Colors.secondaryText : AppTheme.Colors.tertiaryText)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
