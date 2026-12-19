import StockPlanShared
import SwiftUI

/// A zone chip: the zone word in the text ink on a 12% fill of the zone
/// colour, led by a dot of that colour. The two golden zones add a gold ring
/// and a sparkle that VoiceOver skips. Chip text stays in the text ink
/// because six zone colours cannot all pass 4.5:1 as text and still tell
/// neighbours apart (see DESIGN.md, Cadence zones).
struct CadenceZoneBadge: View {
  enum Size {
    case small, regular

    var typography: Typography { self == .small ? .caption : .small }
    var dot: CGFloat { self == .small ? 6 : 8 }
  }

  let kind: CadenceZoneKind
  var size: Size = .regular

  private var style: CadenceZoneStyle { .of(kind) }

  var body: some View {
    HStack(spacing: AppTheme.Spacing.xs) {
      if style.isGolden {
        Image(systemName: "sparkle")
          .foregroundStyle(AppTheme.Colors.secondaryTint)
          .accessibilityHidden(true)
      } else {
        Circle()
          .fill(style.color)
          .frame(width: size.dot, height: size.dot)
          .accessibilityHidden(true)
      }
      Text(style.title)
        .foregroundStyle(AppTheme.Colors.foreground)
        .lineLimit(1)
    }
    // The app's type scale, like the text around the chip.
    .typography(size.typography, weight: .semibold)
    .padding(.horizontal, AppTheme.Spacing.sm)
    .padding(.vertical, AppTheme.Spacing.xs)
    .background(style.color.opacity(0.12), in: Capsule())
    .overlay {
      if style.isGolden {
        Capsule().strokeBorder(AppTheme.Colors.secondaryTint, lineWidth: 1.5)
      }
    }
    // A chip never wraps; the row around it decides what gives way.
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(style.accessibilityLabel)
  }
}

#Preview("Zones") {
  VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
    ForEach(CadenceZoneKind.allCases, id: \.self) { kind in
      HStack {
        CadenceZoneBadge(kind: kind)
        CadenceZoneBadge(kind: kind, size: .small)
      }
    }
  }
  .padding()
  .background(AppTheme.Colors.pageBackground)
}
