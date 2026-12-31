import SwiftUI
import StockPlanShared

// MARK: - Form Sheet Header

/// A centered sheet header with title and dismiss button.
/// Replaces the NavigationStack toolbar pattern for sheets.
struct FormSheetHeader: View {
  let title: String
  var subtitle: String?
  let onDismiss: () -> Void

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    ZStack {
      // Title
      VStack(spacing: 2) {
        Text(title)
          .typography(.label, weight: .semibold)

        if let subtitle {
          Text(subtitle)
            .typography(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .multilineTextAlignment(.center)
      // Clear of the button on both sides, so large text wraps instead of running under it.
      .padding(.horizontal, 52)

      // Dismiss
      HStack {
        Button("Dismiss", systemImage: "xmark", action: onDismiss)
          .labelStyle(.iconOnly)
          .typography(.caption, weight: .bold)
          .foregroundStyle(.secondary)
          .frame(width: 44, height: 44)
          .contentShape(.circle)
          .appGlassEffect(.circle, interactive: true)

        Spacer()
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 14)
    .padding(.bottom, 10)
  }
}

// MARK: - Form Card

/// A rounded card container for grouping form fields.
struct FormCard<Content: View>: View {
  var title: String?
  @ViewBuilder let content: () -> Content

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let title {
        Text(title.uppercased())
          .typography(.caption, weight: .semibold)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 20)
          .padding(.bottom, 8)
      }

      VStack(spacing: 0) {
        content()
      }
      .appCardSurface(cornerRadius: AppTheme.Radius.card)
      .clipShape(.rect(cornerRadius: AppTheme.Radius.card))
    }
  }
}

// MARK: - Form Icon

extension View {
  /// The icon column of a form row: 24 points, or as wide as the icon at the
  /// largest text sizes, where the icon would cover the text beside it.
  func formIconFrame() -> some View {
    modifier(FormIconFrame())
  }
}

private struct FormIconFrame: ViewModifier {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  func body(content: Content) -> some View {
    content.frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 24, alignment: .center)
  }
}

// MARK: - Form Row

/// A single form row with an optional leading icon, label, and trailing content.
struct FormRow<Trailing: View>: View {
  let icon: String?
  let iconColor: Color?
  let label: String
  @ViewBuilder let trailing: () -> Trailing

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  init(
    icon: String? = nil,
    iconColor: Color? = nil,
    label: String,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.icon = icon
    self.iconColor = iconColor
    self.label = label
    self.trailing = trailing
  }

  var body: some View {
    Group {
      // Side by side, a large label and control push the form off the screen.
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 12) { iconAndLabel }
          trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        HStack(spacing: 12) {
          iconAndLabel

          Spacer(minLength: 4)

          trailing()
            .multilineTextAlignment(.trailing)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(
      AppTheme.Colors.elevatedCardBackground(for: colorScheme)
        .opacity(0.6)
    )
  }

  @ViewBuilder
  private var iconAndLabel: some View {
    if let icon {
      Image(systemName: icon)
        .accessibilityHidden(true)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(iconColor ?? .secondary)
        .formIconFrame()
    }

    Text(label)
      .typography(.label)
      .foregroundStyle(.primary)
  }
}

/// A note right under a `FormRow`, in line with the row's label.
struct FormRowNote<Content: View>: View {
  @ViewBuilder let content: Content

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 16 : 52)
      .padding(.trailing, 16)
      .padding(.bottom, 12)
      .background(AppTheme.Colors.elevatedCardBackground(for: colorScheme).opacity(0.6))
  }
}

/// A form row with a text field as the trailing content.
struct FormTextField: View {
  let icon: String?
  let iconColor: Color?
  let placeholder: String
  @Binding var text: String
  var keyboardType: UIKeyboardType = .default
  var autocapitalization: TextInputAutocapitalization = .sentences
  var disableAutocorrection: Bool = false
  var isCurrencyField: Bool = false

  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isFocused: Bool

  init(
    icon: String? = nil,
    iconColor: Color? = nil,
    placeholder: String,
    text: Binding<String>,
    keyboardType: UIKeyboardType = .default,
    autocapitalization: TextInputAutocapitalization = .sentences,
    disableAutocorrection: Bool = false,
    isCurrencyField: Bool = false
  ) {
    self.icon = icon
    self.iconColor = iconColor
    self.placeholder = placeholder
    self._text = text
    self.keyboardType = keyboardType
    self.autocapitalization = autocapitalization
    self.disableAutocorrection = disableAutocorrection
    self.isCurrencyField = isCurrencyField
  }

  var body: some View {
    HStack(spacing: 12) {
      if let icon {
        Image(systemName: icon)
          .accessibilityHidden(true)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(iconColor ?? .secondary)
          .formIconFrame()
      }

      TextField(placeholder, text: $text)
        .typography(.label)
        .keyboardType(keyboardType)
        .textInputAutocapitalization(autocapitalization)
        .autocorrectionDisabled(disableAutocorrection)
        .focused($isFocused)
        .onChange(of: text) { _, newValue in
          if isCurrencyField {
            text = MoneyInputParser.filtered(newValue)
          }
        }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
    .background(
      isFocused
        ? AppTheme.Colors.tintSoft(for: colorScheme)
        : Color.clear
    )
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .animation(.easeInOut(duration: 0.15), value: isFocused)
  }
}

// MARK: - Form Divider

/// A thin divider used between form rows inside a FormCard.
struct FormDivider: View {
  var leadingInset: CGFloat = 16

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Rectangle()
      .fill(AppTheme.Colors.separator(for: colorScheme).opacity(0.3))
      .frame(height: 0.5)
      .padding(.leading, leadingInset)
  }
}

// MARK: - Form Action Bar

/// A floating bottom bar with a primary capsule button.
struct FormActionBar: View {
  let primaryLabel: String
  var secondaryText: String?
  var isLoading: Bool = false
  var isDisabled: Bool = false
  var accessibilityIdentifier: String? = nil
  let onPrimary: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var isKeyboardShown = false

  var body: some View {
    VStack(spacing: 0) {
      Divider().opacity(0.3)

      HStack(spacing: 12) {
        if let secondaryText {
          Text(secondaryText)
            .typography(.small)
            .foregroundStyle(.secondary)
        }

        // The number pad has no key that closes it.
        if isKeyboardShown {
          Button(action: hideKeyboard) {
            Image(systemName: "keyboard.chevron.compact.down")
              .font(.title3)
              .foregroundStyle(AppTheme.Colors.tint)
              // An icon: at the largest sizes the width goes to the label.
              .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
              .frame(minWidth: 44, minHeight: 44)
              .contentShape(.rect)
          }
          .buttonStyle(PressableStyle())
          .accessibilityLabel(Text("Hide keyboard"))
          .accessibilityIdentifier("form.hideKeyboardButton")
        }

        Spacer()

        Button(action: onPrimary) {
          HStack(spacing: 6) {
            if isLoading {
              ProgressView()
                .tint(Color(.systemBackground))
                .scaleEffect(0.8)
            }
            Text(primaryLabel)
              .font(.headline)
              .fontWeight(.bold)
              .fixedSize(horizontal: false, vertical: true)
            if !isLoading, !typeSize.isAccessibilitySize {
              Image(systemName: "arrow.right")
                .font(.subheadline.weight(.bold))
            }
          }
          .foregroundStyle(Color(.systemBackground))
          .padding(.horizontal, 24)
          .padding(.vertical, 12)
          .background(
            (isDisabled ? AppTheme.Colors.disabled : AppTheme.Colors.tint(for: colorScheme)),
            in: Capsule()
          )
        }
        .buttonStyle(PressableStyle())
        .disabled(isDisabled || isLoading)
        .animation(.easeInOut(duration: 0.2), value: isDisabled)
        .accessibilityIdentifier(accessibilityIdentifier ?? "")
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
      // Only the background runs to the screen's edge. On the row itself, iOS 27
      // moves the button too: behind the keyboard, or onto the home indicator.
      .background {
        Color.clear
          .appGlassEffect(.rect(cornerRadius: .zero))
          .ignoresSafeArea(.container, edges: .bottom)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
      isKeyboardShown = true
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
      isKeyboardShown = false
    }
  }

  private func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
  }
}

// MARK: - Form Info Tag

/// A non-editable display tag (pill) used for locked values like symbol or month.
struct FormInfoTag: View {
  let text: String
  var icon: String?

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(spacing: 6) {
      if let icon {
        Image(systemName: icon)
          .font(.caption.weight(.semibold))
      }
      Text(text)
        .typography(.small, weight: .semibold)
    }
    .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(AppTheme.Colors.tintSoft(for: colorScheme), in: Capsule())
  }
}

// MARK: - Form Error Banner

/// Inline error banner that appears in form sheets.
struct FormErrorBanner: View {
  let message: String
  /// For a banner that stays in sight, so that it leaves room for the form.
  var maximumTextSize = DynamicTypeSize.accessibility5

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(AppTheme.Colors.dangerText(for: colorScheme))
      Text(message)
        .font(TypographyStyle(.small).font(upTo: maximumTextSize))
        .foregroundStyle(AppTheme.Colors.dangerText(for: colorScheme))
    }
    .dynamicTypeSize(...maximumTextSize)
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AppTheme.Colors.danger.opacity(colorScheme == .dark ? 0.15 : 0.08), in: .rect(cornerRadius: AppTheme.Radius.control))
    .appCardSurface(cornerRadius: AppTheme.Radius.control)
  }
}

// MARK: - Currency Input Field

// MARK: - Pillar Picker with Color Preview

/// A pillar selector with color indicator for better visual feedback.
struct PillarPicker: View {
  let label: String
  let icon: String?
  let iconColor: Color?
  /// A budget can have pillars of the user's own beside the standard ones.
  var pillars: [BudgetPillar] = BudgetPillar.allCases
  @Binding var selectedPillar: BudgetPillar

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    FormRow(icon: icon, iconColor: iconColor, label: label) {
      // The chip is the menu's label, so tapping it opens the picker. (It used to sit beside a
      // zero-width, transparent Picker that could not be tapped, so the pillar could not change.)
      Menu {
        Picker(label, selection: $selectedPillar) {
          ForEach(pillars, id: \.self) { pillar in
            Text(pillar.title).tag(pillar)
          }
        }
      } label: {
        HStack(spacing: 6) {
          Circle()
            .fill(selectedPillar.color(for: colorScheme))
            .frame(width: 10, height: 10)

          Text(selectedPillar.title)
            .typography(.label)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
          RoundedRectangle(cornerRadius: 6)
            .fill(selectedPillar.color(for: colorScheme).opacity(0.1))
        )
      }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
      .accessibilityValue(selectedPillar.title)
    }
  }
}

// MARK: - Split Mode Indicator

/// Visual indicator for expense split mode (personal/shared).
struct SplitModeIndicator: View {
  @Binding var splitMode: ExpenseSplitMode
  @Binding var userSharePercent: Double

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(spacing: 12) {
      FormRow(icon: "person.2", iconColor: AppTheme.Colors.success, label: String(localized: "Mode")) {
        HStack(spacing: 6) {
          Image(systemName: splitMode == .personal ? "person.fill" : "person.2.fill")
            .font(.caption.weight(.semibold))
          Picker("Mode", selection: $splitMode) {
            Text("Personal").tag(ExpenseSplitMode.personal)
            Text("Shared").tag(ExpenseSplitMode.shared)
          }
          .labelsHidden()
          .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        }
      }

      if splitMode == .shared {
        FormDivider()
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Label("Your Share", systemImage: "person.crop.circle.badge.checkmark")
              .font(.subheadline.weight(.medium))
            Spacer()
            Text("\(Int(userSharePercent.rounded()))%")
              .typography(.label, weight: .semibold)
              .foregroundStyle(.secondary)
          }
          Slider(value: $userSharePercent, in: 0...100, step: 1)
            .tint(AppTheme.Colors.success)
          HStack(spacing: 8) {
            Text("You pay")
            Spacer()
            Text("Partner pays")
          }
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
      }
    }
  }
}
