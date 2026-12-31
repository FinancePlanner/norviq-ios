import StockPlanShared
import SwiftUI

/// What a module shows. Old data, or data whose refresh failed, is `ready`
/// with a stale `meta`.
enum ModuleState {
  case ready, loading
  case empty(message: String, actionTitle: String? = nil, action: (() -> Void)? = nil)
  case filtered(onClear: () -> Void)
  /// Nothing was ever loaded. `onRetry` sets the state to `loading` while it
  /// works: only then can the module say that it failed a second time.
  case error(message: String, onRetry: () -> Void)
  case pro(benefit: String, onUpgrade: () -> Void)
}

/// One figure of a module. With both, the change is shown and not the caption.
struct ModuleMetric: Identifiable {
  let id: String
  let label: LocalizedStringKey
  let value: String
  var change: DeltaText.Model?
  var caption: String?
}

/// One question about market data, with its source (DESIGN.md, Intelligence
/// register): title, badge, insight, figures, body, source line.
///
/// - `code` is 3 or 4 capital letters, never translated and never read aloud.
/// - `content` is one chart, table or list, never a card. Tabs and a range
///   picker are its first views. It is drawn only when the state is `ready`,
///   and as a grey placeholder while loading, so give it sample values then.
/// - When `meta.stale` is true the module leaves out the insight and every
///   change of `metrics`. It cannot see inside `content`: the caller keeps
///   changes (arrows, percentages, "up since") out of it.
struct ModuleCard<Actions: View, Content: View>: View {
  private typealias Rules = ModuleCard<EmptyView, EmptyView>

  private let title: LocalizedStringResource
  private let code: String?
  private let state: ModuleState
  private let meta: DataMeta?
  private let metrics: [ModuleMetric]
  private let badge: RegimeBadge?
  private let insight: String?
  private let onExpand: (() -> Void)?
  private let actions: Actions
  private let content: Content

  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.moduleFillsHeight) private var fillsHeight
  @Environment(\.moduleAnnounce) private var announce

  @AccessibilityFocusState private var isTitleFocused: Bool
  /// Where VoiceOver was when a button of the body was pressed.
  @State private var pressed: NSObject?
  @State private var speech: ModuleSpeech
  @State private var hasAppeared = false
  @State private var opacity = 1.0

  init(
    _ title: LocalizedStringResource,
    code: String? = nil,
    state: ModuleState = .ready,
    meta: DataMeta? = nil,
    metrics: [ModuleMetric] = [],
    badge: RegimeBadge? = nil,
    insight: String? = nil,
    onExpand: (() -> Void)? = nil,
    @ViewBuilder actions: () -> Actions,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.code = code
    self.state = state
    self.meta = meta
    self.metrics = metrics
    self.badge = badge
    self.insight = insight
    self.onExpand = onExpand
    self.actions = actions()
    self.content = content()
    _speech = State(initialValue: ModuleSpeech(first: ModulePhase(state)))
  }

  private let gap = AppTheme.Spacing.md

  var body: some View {
    GlassCard(padding: horizontalSizeClass == .regular ? AppTheme.Spacing.lg : AppTheme.Spacing.md) {
      VStack(alignment: .leading, spacing: gap) {
        VStack(alignment: .leading, spacing: gap) {
          header
          stateBody
        }
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        if let meta {
          source(meta)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .opacity(opacity)
    .onAppear(perform: fadeInOnce)
    .onChange(of: ModulePhase(state)) { old, new in
      phaseChanged(from: old, to: new)
    }
  }

  // MARK: - Header

  /// `.typography` fonts follow the device's text size and not the limit the
  /// app sets on SwiftUI's, so the layout for large text looks at both.
  private var isLargeText: Bool {
    Rules.usesLargeTextLayout(
      environment: dynamicTypeSize, device: UITraitCollection.current.preferredContentSizeCategory
    )
  }

  @ViewBuilder private var header: some View {
    if isLargeText {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        codeText
        titleText
        actionRow
      }
    } else {
      HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
        codeText
        titleText
          .frame(maxWidth: .infinity, alignment: .leading)
        // The buttons are taller than the title's line. This keeps them from
        // pushing the header apart.
        actionRow
          .padding(.vertical, -AppTheme.Spacing.md)
          .padding(.trailing, -AppTheme.Spacing.md)
      }
    }
  }

  @ViewBuilder private var codeText: some View {
    if let code {
      Text(verbatim: code)
        .font(.system(.caption, design: .monospaced, weight: .semibold))
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .accessibilityHidden(true)
    }
  }

  private var titleText: some View {
    Text(verbatim: localized(title))
      .typography(.small, weight: .semibold)
      .foregroundStyle(AppTheme.Colors.foreground)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
      .accessibilityFocused($isTitleFocused)
  }

  @ViewBuilder private var actionRow: some View {
    if Actions.self != EmptyView.self || onExpand != nil {
      HStack(spacing: isLargeText ? AppTheme.Spacing.lg : 0) {
        actions
        if let onExpand {
          Button(action: onExpand) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
          }
          .accessibilityLabel(Text(verbatim: localized("Open \(localized(title)) full screen")))
        }
      }
      .buttonStyle(ModuleActionStyle())
    }
  }

  // MARK: - States

  @ViewBuilder private var stateBody: some View {
    if Rules.showsContent(state) {
      summary
      if !metrics.isEmpty {
        ModuleFigures(metrics: Rules.visibleMetrics(metrics, meta: meta), isLargeText: isLargeText)
      }
      content
    } else {
      replacement
    }
  }

  /// What stands in the place of the content.
  @ViewBuilder private var replacement: some View {
    switch state {
    case .ready:
      EmptyView()
    case .loading:
      VStack(alignment: .leading, spacing: gap) { content }
        .redacted(reason: .placeholder)
        .disabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: localized("Loading")))
    case let .empty(message, actionTitle, action):
      notice(actionTitle: actionTitle, action: action) {
        Text(verbatim: message).typography(.small, weight: .semibold)
      }
    case let .filtered(onClear):
      notice(actionTitle: localized("Clear filters"), action: onClear) {
        Text(verbatim: localized("Nothing matches")).typography(.small, weight: .semibold)
      }
    case let .error(message, onRetry):
      // Not `ErrorRetryView`: its title is larger than the module's, its icon
      // means no network, and its press cannot be followed for VoiceOver.
      notice(systemImage: "exclamationmark.triangle", actionTitle: localized("Try again"), action: onRetry) {
        Text(verbatim: localized("Something went wrong")).typography(.small, weight: .semibold)
        Text(verbatim: message).typography(.small).foregroundStyle(AppTheme.Colors.secondaryText)
      }
    case let .pro(benefit, onUpgrade):
      notice(systemImage: "lock", actionTitle: localized("See plans"), action: onUpgrade) {
        Text(verbatim: benefit).typography(.small)
      }
    }
  }

  /// The badge and the insight share a line when both fit on it.
  @ViewBuilder private var summary: some View {
    let insight = Rules.visibleInsight(insight, meta: meta).map(InsightLine.init)
    if badge != nil || insight != nil {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppTheme.Spacing.sm) {
          badge
          insight
        }
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
          badge
          insight
        }
      }
    }
  }

  /// Words in the middle of the body, with the one thing to do about them.
  private func notice(
    systemImage: String? = nil, actionTitle: String?, action: (() -> Void)?, @ViewBuilder words: () -> some View
  ) -> some View {
    VStack(spacing: gap) {
      if let systemImage {
        Image(systemName: systemImage)
          .typography(.title, weight: .regular)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .accessibilityHidden(true)
      }
      words()
        .foregroundStyle(AppTheme.Colors.foreground)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      if let actionTitle, let action {
        Button {
          pressed = voiceOverElement
          action()
        } label: {
          Text(verbatim: actionTitle).typography(.small, weight: .semibold)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        // Not the app's gold: a page can hold several of these.
        .tint(AppTheme.Colors.foreground)
      }
    }
    .padding(.vertical, gap)
    .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil)
  }

  // MARK: - Source

  /// A linked source has the room for a finger inside it. That room takes the
  /// place of the space under the separator and of the padding below.
  private func source(_ meta: DataMeta) -> some View {
    let isLink = SourceFooter.Model.link(meta.sourceUrl) != nil
    let endsWithLink = isLink && (meta.notice ?? "").isEmpty
    return VStack(spacing: isLink ? 0 : gap) {
      Hairline().frame(height: 1)
      SourceFooter(meta)
    }
    .padding(.bottom, endsWithLink ? -gap : 0)
  }

  // MARK: - Behaviour

  /// Starts opaque, so a picture of a view that never appears is not blank.
  private func fadeInOnce() {
    guard !hasAppeared else { return }
    hasAppeared = true
    guard !reduceMotion else { return }
    opacity = 0
    withAnimation(AppMotion.dataReveal) { opacity = 1 }
  }

  private var voiceOverElement: NSObject? {
    UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject
  }

  private func phaseChanged(from old: ModulePhase, to new: ModulePhase) {
    if !new.keepsAction(of: old) {
      // The pressed button has just gone. If VoiceOver is still on it, it would
      // jump to the top of the screen. Compared by element: the value of an
      // `AccessibilityFocusState` arrives too late to say where VoiceOver is.
      if let pressed, pressed === voiceOverElement { focusTitle() }
      pressed = nil
    }
    if let words = speech.words(for: new, isStale: meta?.stale == true, locale: locale) {
      announce(words)
    }
  }

  private func focusTitle() {
    // Still true from the last time, it would not count as a change.
    isTitleFocused = false
    Task {
      await Task.yield()
      isTitleFocused = true
    }
  }

  private func localized(_ text: LocalizedStringResource) -> String {
    text.localized(in: locale)
  }
}

extension ModuleCard where Actions == EmptyView {
  init(
    _ title: LocalizedStringResource,
    code: String? = nil,
    state: ModuleState = .ready,
    meta: DataMeta? = nil,
    metrics: [ModuleMetric] = [],
    badge: RegimeBadge? = nil,
    insight: String? = nil,
    onExpand: (() -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.init(
      title, code: code, state: state, meta: meta, metrics: metrics, badge: badge, insight: insight,
      onExpand: onExpand, actions: { EmptyView() }, content: content
    )
  }
}

// MARK: - Rules

extension ModuleCard where Actions == EmptyView, Content == EmptyView {
  /// The badge, the insight, the figures and the body.
  static func showsContent(_ state: ModuleState) -> Bool {
    if case .ready = state { true } else { false }
  }

  /// A change measured on old data says nothing about today, so only the
  /// values stay.
  static func visibleMetrics(_ metrics: [ModuleMetric], meta: DataMeta?) -> [ModuleMetric] {
    guard meta?.stale == true else { return metrics }
    return metrics.map { metric in
      var metric = metric
      metric.change = nil
      return metric
    }
  }

  static func visibleInsight(_ insight: String?, meta: DataMeta?) -> String? {
    meta?.stale == true ? nil : insight
  }

  /// One column of figures, and a header with a line for each of its parts.
  static func usesLargeTextLayout(environment: DynamicTypeSize, device: UIContentSizeCategory) -> Bool {
    environment.isAccessibilitySize || device.isAccessibilityCategory
  }
}

// MARK: - What VoiceOver hears

/// A `ModuleState` without its closures, to see when it changes.
nonisolated enum ModulePhase: Equatable {
  case ready, loading, filtered
  case empty(String)
  case error(String)
  case pro(String)

  init(_ state: ModuleState) {
    self = switch state {
    case .ready: .ready
    case .loading: .loading
    case .filtered: .filtered
    case let .empty(message, _, _): .empty(message)
    case let .error(message, _): .error(message)
    case let .pro(benefit, _): .pro(benefit)
    }
  }

  /// The same button is still there: only the words beside it differ.
  func keepsAction(of old: ModulePhase) -> Bool {
    switch (old, self) {
    case (.empty, .empty), (.error, .error), (.pro, .pro), (.filtered, .filtered): true
    default: false
    }
  }
}

/// Which changes of a module are said aloud. The state it appears in is not,
/// and neither is a first load that works: a screen of modules would talk over
/// itself.
nonisolated struct ModuleSpeech {
  private var isFirstLoad: Bool

  init(first: ModulePhase) {
    isFirstLoad = first == .loading
  }

  mutating func words(for phase: ModulePhase, isStale: Bool, locale: Locale) -> String? {
    let wasFirstLoad = isFirstLoad
    isFirstLoad = false
    if case let .error(message) = phase { return message }
    guard !wasFirstLoad else { return nil }
    let words: LocalizedStringResource
    switch phase {
    case .loading: words = "Loading"
    case .ready: words = isStale ? "Out of date" : "Loaded"
    case .filtered: words = "Nothing matches"
    case let .empty(message), let .error(message), let .pro(message): return message
    }
    return words.localized(in: locale)
  }
}

extension EnvironmentValues {
  /// Says a change of a module aloud. High priority, because the focus often
  /// moves to the title at the same time and would cut the words off.
  @Entry var moduleAnnounce: @MainActor @Sendable (String) -> Void = { words in
    var announcement = AttributedString(words)
    announcement.accessibilitySpeechAnnouncementPriority = .high
    AccessibilityNotification.Announcement(announcement).post()
  }
}

private extension LocalizedStringResource {
  /// In the language chosen in the app, which can differ from the bundle's
  /// until the next launch.
  nonisolated func localized(in locale: Locale) -> String {
    var copy = self
    copy.locale = locale
    return String(localized: copy)
  }
}

// MARK: - Parts

/// One row of all figures when every one of them fits on its line, else two
/// columns. One column for large text.
private struct ModuleFigures: View {
  let metrics: [ModuleMetric]
  let isLargeText: Bool

  var body: some View {
    if isLargeText {
      grid(columns: 1)
    } else {
      ViewThatFits(in: .horizontal) {
        grid(columns: metrics.count)
        grid(columns: 2)
      }
    }
  }

  private func grid(columns: Int) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
      ForEach(Array(stride(from: 0, to: metrics.count, by: columns)), id: \.self) { start in
        if start > 0 {
          Hairline().frame(height: 1)
        }
        EqualColumns(count: columns, spacing: AppTheme.Spacing.lg) {
          ForEach(metrics[start..<min(start + columns, metrics.count)]) { metric in
            MetricTile(
              metric.label, value: metric.value, caption: metric.caption, surface: .plain, change: metric.change
            )
            .overlay(alignment: .leading) {
              if metric.id != metrics[start].id {
                Hairline().frame(width: 1).offset(x: -AppTheme.Spacing.sm)
              }
            }
          }
        }
      }
    }
  }
}

private struct Hairline: View {
  var body: some View {
    Rectangle().fill(AppTheme.Colors.separator).accessibilityHidden(true)
  }
}

/// A row of `count` columns of one width. An `HStack` or a `Grid` of flexible
/// tiles says that it fits when the sum of the tiles does, and then cuts the
/// widest one. This one fits only when each tile fits in its own column.
private struct EqualColumns: Layout {
  let count: Int
  let spacing: CGFloat

  private func columnWidth(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
    guard let width = proposal.width, width.isFinite else {
      return subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }
    return max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let column = columnWidth(proposal, subviews)
    let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
    return CGSize(width: column * CGFloat(count) + spacing * CGFloat(count - 1), height: heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let column = columnWidth(ProposedViewSize(bounds.size), subviews)
    for (index, subview) in subviews.enumerated() {
      subview.place(
        at: CGPoint(x: bounds.minX + CGFloat(index) * (column + spacing), y: bounds.minY),
        proposal: ProposedViewSize(width: column, height: bounds.height)
      )
    }
  }
}

/// The icon buttons of a module's header, with 44 pt to touch.
private struct ModuleActionStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .labelStyle(.iconOnly)
      .typography(.small, weight: .semibold)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .frame(minWidth: 44, minHeight: 44)
      .contentShape(.rect)
      .opacity(configuration.isPressed ? 0.6 : 1)
  }
}
