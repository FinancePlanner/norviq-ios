import StockPlanShared
import SwiftUI
import XCTest
@testable import financeplan

/// The shared module card: what it shows in each state, how it is laid out and
/// what it says to VoiceOver. All values are invented samples.
@MainActor
final class ModuleCardTests: XCTestCase {
  private let english = Locale(identifier: "en_US")
  private let portuguese = Locale(identifier: "pt_PT")

  private func meta(stale: Bool = false, sourceUrl: String? = nil) -> DataMeta {
    DataMeta(
      source: "Sample source", sourceUrl: sourceUrl, asOf: "2026-09-30", updatedAt: "2026-10-01T06:00:00Z",
      cadence: .quarterly, stale: stale, notice: nil
    )
  }

  private let change = DeltaText.Model(
    glyph: "\u{25B2}", text: "\u{25B2} +2.0% desde o último trimestre",
    accessibilityLabel: "em alta +2.0% desde o último trimestre", tone: .gain
  )

  private func metrics(_ count: Int = 4) -> [ModuleMetric] {
    (0..<count).map {
      ModuleMetric(id: "\($0)", label: "Valor médio investido", value: "\($0)1 000", change: change, caption: "de 40")
    }
  }

  private let longTitle: LocalizedStringResource =
    "Participação dos investidores institucionais no capital das empresas da sua carteira"

  // MARK: - What is shown

  func testStaleDataKeepsTheValuesAndDropsEveryChange() {
    let shown = ModuleCard.visibleMetrics(metrics(), meta: meta(stale: true))
    XCTAssertEqual(shown.map(\.value), metrics().map(\.value))
    XCTAssertEqual(shown.map(\.caption), metrics().map(\.caption))
    XCTAssertTrue(shown.allSatisfy { $0.change == nil })
  }

  func testFreshOrUnknownDataKeepsTheChanges() {
    for meta in [meta(), nil] {
      let shown = ModuleCard.visibleMetrics(metrics(), meta: meta)
      XCTAssertEqual(shown.map(\.value), metrics().map(\.value))
      XCTAssertEqual(shown.map(\.change), metrics().map(\.change))
    }
  }

  func testStaleDataDropsTheInsight() {
    XCTAssertNil(ModuleCard.visibleInsight("More funds bought.", meta: meta(stale: true)))
    XCTAssertEqual(ModuleCard.visibleInsight("More funds bought.", meta: meta()), "More funds bought.")
    XCTAssertEqual(ModuleCard.visibleInsight("More funds bought.", meta: nil), "More funds bought.")
  }

  private var otherStates: [ModuleState] {
    [
      .loading, .empty(message: "None yet."), .filtered(onClear: {}), .error(message: "Offline.", onRetry: {}),
      .pro(benefit: "See every fund.", onUpgrade: {})
    ]
  }

  func testOnlyReadyShowsContent() {
    XCTAssertTrue(ModuleCard.showsContent(.ready))
    for state in otherStates {
      XCTAssertFalse(ModuleCard.showsContent(state), "\(ModulePhase(state))")
    }
  }

  /// Else an empty or a failed tab would be a dead end.
  func testEveryStateButProShowsTheTabs() {
    for state in [.ready] + otherStates {
      let isPro = if case .pro = state { true } else { false }
      XCTAssertEqual(ModuleCard.showsTabs(state), !isPro, "\(ModulePhase(state))")
    }
  }

  func testABadgeIsNeverGreenOrRed() {
    XCTAssertEqual(RegimeBadge.color(.flat), AppTheme.Colors.flat)
    XCTAssertEqual(RegimeBadge.color(.info), AppTheme.Colors.info)
    XCTAssertEqual(RegimeBadge.color(.warning), AppTheme.Colors.warning)
  }

  // MARK: - Layout

  private func size(_ view: some View, width: CGFloat = 390) -> CGSize {
    UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 10000))
  }

  private func height(_ view: some View, width: CGFloat = 390) -> CGFloat {
    size(view, width: width).height
  }

  private func card(
    _ state: ModuleState = .ready, meta: DataMeta? = nil, metrics: [ModuleMetric] = [],
    badge: RegimeBadge? = nil, insight: String? = nil
  ) -> some View {
    ModuleCard("Owners", state: state, meta: meta, metrics: metrics, badge: badge, insight: insight) {
      Color.clear.frame(height: 100)
    }
  }

  func testBadgeInsightAndFiguresShowOnlyWhenReady() {
    let badge = RegimeBadge("Neutral", tone: .info)
    XCTAssertGreaterThan(
      height(card(metrics: metrics(), badge: badge, insight: "More funds bought.")), height(card())
    )
    for state in otherStates {
      XCTAssertEqual(
        height(card(state, metrics: metrics(), badge: badge, insight: "More funds bought.")), height(card(state)),
        "\(ModulePhase(state))"
      )
    }
  }

  func testTheSourceLineShowsInEveryState() {
    for state in [.ready] + otherStates {
      XCTAssertGreaterThan(height(card(state, meta: meta())), height(card(state)) + 20, "\(ModulePhase(state))")
    }
  }

  /// A separator above it, and the usual gap on both sides of that.
  func testTheSourceLineAddsItsHeightASeparatorAndTwoGaps() {
    let line = height(SourceFooter(meta()).frame(width: 366))
    let added = height(card(meta: meta())) - height(card())
    XCTAssertEqual(added, line + 1 + 2 * AppTheme.Spacing.md, accuracy: 1)
    // A linked source is taller by the finger room, which also replaces the gap
    // above it and the padding below it.
    let link = height(card(meta: meta(sourceUrl: "https://example.com"))) - height(card())
    XCTAssertEqual(link, 44 + 1 + AppTheme.Spacing.md - AppTheme.Spacing.md, accuracy: 1)
  }

  func testAModuleWithNothingOptionalHasNoGapForIt() {
    let bare = height(ModuleCard("Owners") { EmptyView() })
    XCTAssertEqual(height(card()), bare + 100 + AppTheme.Spacing.md, accuracy: 1)
  }

  /// The tabs and one gap in every state but Pro. Without tabs there is no gap:
  /// `testAModuleWithNothingOptionalHasNoGapForIt`.
  func testTabsAddTheirHeightAndOneGap() {
    for state in [.ready] + otherStates {
      let tabbed = ModuleCard("Owners", state: state, tabs: { Color.clear.frame(height: 32) }, content: {
        Color.clear.frame(height: 100)
      })
      let added = ModuleCard.showsTabs(state) ? 32 + AppTheme.Spacing.md : 0
      XCTAssertEqual(height(tabbed) - height(card(state)), added, accuracy: 0.5, "\(ModulePhase(state))")
    }
  }

  /// Directly under the title: a finger or VoiceOver on a tab stays on it when
  /// the figures go.
  func testTheTabsDoNotMoveWhenTheFiguresGo() async throws {
    func top(_ state: ModuleState) async throws -> CGFloat {
      var top: CGFloat?
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 900))
      let view = ModuleCard(
        "Owners", state: state, metrics: metrics(), badge: RegimeBadge("Neutral", tone: .info),
        insight: "More funds bought.",
        tabs: {
          Color.clear.frame(height: 32).onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("card")).minY } action: { top = $0 }
        },
        content: { Color.clear.frame(height: 100) }
      )
      window.rootViewController = UIHostingController(rootView: view.coordinateSpace(.named("card")))
      window.isHidden = false
      defer { window.isHidden = true }
      try await Task.sleep(for: .milliseconds(300))
      return try XCTUnwrap(top)
    }
    let ready = try await top(.ready)
    for state in otherStates where ModuleCard.showsTabs(state) {
      let other = try await top(state)
      XCTAssertEqual(other, ready, accuracy: 0.5, "\(ModulePhase(state))")
    }
  }

  func testStaleDataLooksLikeAModuleWithoutChangesAndInsight() {
    let bare = metrics().map { ModuleMetric(id: $0.id, label: $0.label, value: $0.value, caption: $0.caption) }
    XCTAssertEqual(
      height(card(meta: meta(stale: true), metrics: metrics(), insight: "More funds bought.")),
      height(card(meta: meta(stale: true), metrics: bare)), accuracy: 0.5
    )
  }

  private func fullCard() -> some View {
    ModuleCard(
      longTitle, code: "OWNR", meta: meta(), metrics: metrics(), badge: RegimeBadge("Neutro", tone: .info),
      insight: "Mais fundos compraram do que venderam no último trimestre.", onExpand: {}
    ) {
      Text(verbatim: "Corpo")
    }
  }

  func testLargestTextIsTallerAndNeverWiderThanThePhone() {
    let usual = size(fullCard().environment(\.dynamicTypeSize, .large))
    let largest = size(fullCard().environment(\.dynamicTypeSize, .accessibility5))
    XCTAssertGreaterThan(largest.height, usual.height)
    XCTAssertLessThanOrEqual(usual.width, 390)
    XCTAssertLessThanOrEqual(largest.width, 390)
  }

  /// A fourth figure needs a row of its own only when there is one column.
  private func fourthFigureHeight(_ size: DynamicTypeSize, clamped: Bool) -> CGFloat {
    func tall(_ count: Int) -> CGFloat {
      let view = card(metrics: metrics(count))
      return clamped
        ? height(view.dynamicTypeSize(...DynamicTypeSize.accessibility3).environment(\.dynamicTypeSize, size))
        : height(view.environment(\.dynamicTypeSize, size))
    }
    return tall(4) - tall(3)
  }

  /// The app limits SwiftUI's text size to accessibility3, the fonts follow the
  /// device beyond that.
  func testFiguresAreInOneColumnAtEveryAccessibilitySize() {
    for size in DynamicTypeSize.allCases {
      for clamped in [false, true] {
        let extra = fourthFigureHeight(size, clamped: clamped)
        if size.isAccessibilitySize {
          XCTAssertGreaterThan(extra, 30, "\(size), clamped: \(clamped)")
        } else {
          XCTAssertEqual(extra, 0, accuracy: 0.5, "\(size), clamped: \(clamped)")
        }
      }
    }
  }

  func testLargeTextOfTheDeviceIsEnoughForTheLargeLayout() {
    for size in DynamicTypeSize.allCases {
      let device = UIContentSizeCategory(size)
      XCTAssertEqual(ModuleCard.usesLargeTextLayout(environment: size, device: .large), size.isAccessibilitySize)
      XCTAssertEqual(ModuleCard.usesLargeTextLayout(environment: .large, device: device), size.isAccessibilitySize)
    }
  }

  func testFiguresShareOneRowWhenEachFitsInItsColumn() {
    let short = (0..<4).map { ModuleMetric(id: "\($0)", label: "A", value: "\($0)") }
    XCTAssertEqual(height(card(metrics: short)), height(card(metrics: Array(short.prefix(1)))), accuracy: 0.5)
    // The sum of the widths fits in 390 pt, a quarter of it does not hold the last one.
    let uneven = short.dropLast() + [ModuleMetric(id: "3", label: "A", value: "48 432 105,05 US$")]
    XCTAssertGreaterThan(
      height(card(metrics: Array(uneven))), height(card(metrics: Array(short.prefix(1)))) + 30
    )
  }

  func testTheButtonsDoNotMakeTheHeaderTaller() {
    let plain = height(ModuleCard("Owners") { EmptyView() })
    let one = height(ModuleCard("Owners", onExpand: {}) { EmptyView() })
    let two = height(ModuleCard("Owners", onExpand: {}, actions: { Button("Share", systemImage: "square.and.arrow.up") {} }, content: { EmptyView() }))
    XCTAssertEqual(one, plain, accuracy: 3)
    XCTAssertEqual(two, plain, accuracy: 3)
  }

  func testPaddingIsWiderInRegularWidth() {
    let compact = height(card().environment(\.horizontalSizeClass, .compact))
    let regular = height(card().environment(\.horizontalSizeClass, .regular))
    XCTAssertEqual(regular - compact, 8, accuracy: 0.5)
  }

  private func row() -> some View {
    ModuleRow {
      ModuleCard("Owners", meta: meta()) { Color.clear.frame(height: 200) }
    } trailing: {
      ModuleCard("Changes", meta: meta()) { Color.clear.frame(height: 80) }
    }
  }

  func testARowIsTwoColumnsInRegularWidthAndOneInCompact() {
    let regular = height(row().environment(\.horizontalSizeClass, .regular), width: 800)
    let compact = height(row().environment(\.horizontalSizeClass, .compact), width: 800)
    XCTAssertLessThan(regular, compact - 80)
    // As tall as the taller of the two and no more.
    let tall = height(card().environment(\.horizontalSizeClass, .regular)) - 100 + 200
    XCTAssertEqual(regular, tall + height(card(meta: meta())) - height(card()), accuracy: 1)
  }

  // MARK: - VoiceOver

  /// What is said while a module goes through `states`.
  private func said(_ states: [ModuleState], isStale: Bool = false, locale: Locale? = nil) -> [String?] {
    var speech = ModuleSpeech(first: ModulePhase(states[0]))
    return states.dropFirst().map {
      speech.words(for: ModulePhase($0), isStale: isStale, locale: locale ?? english)
    }
  }

  private let failed = ModuleState.error(message: "Offline.", onRetry: {})

  func testAFirstLoadIsSilentUnlessItFails() {
    XCTAssertEqual(said([.loading, .ready]), [nil])
    XCTAssertEqual(said([.loading, .empty(message: "None yet.")]), [nil])
    XCTAssertEqual(said([.loading, failed]), ["Offline."])
  }

  func testARetryIsSaidAndThenItsOutcome() {
    XCTAssertEqual(said([failed, .loading, .ready]), ["Loading", "Loaded"])
    XCTAssertEqual(said([.loading, failed, .loading, .ready]), ["Offline.", "Loading", "Loaded"])
    XCTAssertEqual(said([failed, .loading, .ready], isStale: true), ["Loading", "Out of date"])
  }

  func testASecondFailureWithTheSameWordsIsSaidAgain() {
    XCTAssertEqual(said([failed, .loading, failed, .loading, failed]), ["Loading", "Offline.", "Loading", "Offline."])
  }

  func testClearedFiltersAndTheirOutcomesAreSaid() {
    let filtered = ModuleState.filtered(onClear: {})
    XCTAssertEqual(said([filtered, .ready]), ["Loaded"])
    XCTAssertEqual(said([filtered, .loading, .ready]), ["Loading", "Loaded"])
    XCTAssertEqual(said([.ready, filtered]), ["Nothing matches"])
    XCTAssertEqual(said([.ready, .empty(message: "None yet.")]), ["None yet."])
  }

  func testItSpeaksTheLanguageOfTheApp() {
    XCTAssertEqual(
      said([failed, .loading, .ready, .filtered(onClear: {})], locale: portuguese),
      ["A carregar", "Carregado", "Nada corresponde"]
    )
  }

  func testTheFocusMovesOnlyWhenItsButtonGoes() {
    let retry = ModulePhase.error("Offline.")
    XCTAssertTrue(ModulePhase.error("Timed out.").keepsAction(of: retry))
    XCTAssertFalse(ModulePhase.loading.keepsAction(of: retry))
    XCTAssertFalse(ModulePhase.ready.keepsAction(of: .filtered))
    XCTAssertFalse(ModulePhase.empty("None yet.").keepsAction(of: .filtered))
  }

  @Observable
  final class Stage {
    var state: ModuleState
    var meta: DataMeta?
    init(_ state: ModuleState) { self.state = state }
  }

  private struct Stand: View {
    let stage: Stage
    var body: some View {
      ModuleCard("Owners", state: stage.state, meta: stage.meta) { Text(verbatim: "Body") }
    }
  }

  /// The card on screen: it speaks when its state changes, not when it appears
  /// and not when only its data goes out of date.
  func testTheCardSaysEachChangeOnce() async throws {
    var said: [String] = []
    let stage = Stage(failed)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
    window.rootViewController = UIHostingController(
      rootView: Stand(stage: stage)
        .environment(\.moduleAnnounce) { said.append($0) }
        .environment(\.locale, english)
    )
    window.isHidden = false
    defer { window.isHidden = true }
    func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    try await settle()
    XCTAssertEqual(said, [])
    for state in [.loading, failed, .loading, .ready] as [ModuleState] {
      stage.state = state
      try await settle()
    }
    XCTAssertEqual(said, ["Loading", "Offline.", "Loading", "Loaded"])
    stage.meta = meta(stale: true)
    try await settle()
    XCTAssertEqual(said.count, 4)
  }

  /// What the tabs of a module on screen went through.
  final class TabLog {
    var appeared = 0
    var disappeared = 0
    var enabled: [Bool] = []
    var redacted: [Bool] = []
  }

  private struct Tabs: View {
    let log: TabLog
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
      log.enabled.append(isEnabled)
      log.redacted.append(!redactionReasons.isEmpty)
      return Text(verbatim: "Tabs")
        .onAppear { log.appeared += 1 }
        .onDisappear { log.disappeared += 1 }
    }
  }

  private struct TabStand: View {
    let stage: Stage
    let log: TabLog
    var body: some View {
      ModuleCard("Owners", state: stage.state, meta: stage.meta, tabs: { Tabs(log: log) }, content: {
        Text(verbatim: "Body")
      })
    }
  }

  /// One view through every state, or VoiceOver would lose the chosen tab. It
  /// can be used while its data loads.
  func testTheTabsStayTheSameViewInEveryState() async throws {
    let stage = Stage(.ready)
    let log = TabLog()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
    window.rootViewController = UIHostingController(rootView: TabStand(stage: stage, log: log))
    window.isHidden = false
    defer { window.isHidden = true }
    func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    try await settle()
    for state in [.loading, .empty(message: "None yet."), .loading, failed, .filtered(onClear: {}), .ready] as [ModuleState] {
      stage.state = state
      try await settle()
    }
    XCTAssertEqual(log.appeared, 1)
    XCTAssertEqual(log.disappeared, 0)
    XCTAssertFalse(log.enabled.contains(false))
    XCTAssertFalse(log.redacted.contains(true))
    stage.state = .pro(benefit: "See every fund.", onUpgrade: {})
    try await settle()
    XCTAssertEqual(log.disappeared, 1)
  }

  // MARK: - String catalog

  func testModuleStringsHavePortugueseTranslations() throws {
    let catalog = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("financeplan/Localizable.xcstrings")
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
    let strings = try XCTUnwrap(json["strings"] as? [String: Any])
    let expected = [
      "Nothing matches": "Nada corresponde", "Clear filters": "Limpar filtros",
      "Open %@ full screen": "Abrir %@ em ecrã completo", "See plans": "Ver planos", "Loaded": "Carregado",
      "Try again": "Tentar novamente", "Something went wrong": "Algo correu mal", "Loading": "A carregar"
    ]
    for (key, value) in expected {
      let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
      let unit = (localizations?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      XCTAssertEqual(unit?["value"] as? String, value, key)
    }
  }
}
