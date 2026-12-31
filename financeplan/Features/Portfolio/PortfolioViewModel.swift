import Factory
import Foundation
import Observation
import OSLog
import PostHog
import StockPlanShared
import SwiftData

private let portfolioViewModelLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
  category: "PortfolioViewModel"
)

private enum PortfolioPaginationError: LocalizedError {
  case repeatedCursor

  var errorDescription: String? {
    "Portfolio refresh returned a repeated page cursor."
  }
}

struct PortfolioAllocationSlice: Identifiable, Equatable, Sendable {
  let id: String
  let symbol: String
  let value: Double
  /// Percent of total portfolio value (0–100).
  let percentage: Double
}

enum PortfolioTargetAlertDirection: String, CaseIterable, Identifiable {
  case above
  case below

  var id: String { rawValue }

  var title: String {
    switch self {
    case .above: return "Above"
    case .below: return "Below"
    }
  }

  var scenario: String {
    switch self {
    case .above: return "base"
    case .below: return "bear"
    }
  }

  static func fromScenario(_ scenario: String) -> PortfolioTargetAlertDirection {
    scenario.lowercased() == "bear" ? .below : .above
  }
}

@Observable
@MainActor
final class PortfolioViewModel {
  nonisolated deinit {}

  var isLoading = false
  var errorMessage: String?
  var editingStock: StockResponse?
  var isSaving = false
  var isDeletingStock = false
  private(set) var cashBalance: Double = 0
  /// Last summary for the selected scope; the one-page view reads totals from it.
  private(set) var summary: PortfolioSummaryResponse?
  /// The portfolio list `summary` was fetched for.
  private var summaryListId: String?
  /// The summary of the list on screen: nil until it has loaded, also while the
  /// last one is still another list's.
  var currentSummary: PortfolioSummaryResponse? {
    summaryListId == selectedPortfolioListId ? summary : nil
  }
  /// Bumped when a summary lands, so a slower, older answer can tell it is late.
  @ObservationIgnored private var summaryRevision = 0

  /// The last values stay on screen, because a load or a pull-to-refresh failed
  /// after a good one, or the 20-second refresh keeps failing.
  var refreshFailed: Bool {
    reloadFailed || performanceReloadFailed || missedLiveRefreshes >= Self.liveRefreshMissesToReport
  }
  private var reloadFailed = false
  private var performanceReloadFailed = false
  /// Live refreshes that failed in a row for the list on screen.
  private var missedLiveRefreshes = 0
  /// One or two misses pass in silence, the next refresh is seconds away.
  private static let liveRefreshMissesToReport = 3

  var onePageModel: PortfolioOnePageModel {
    PortfolioOnePageModel(pnl: Array(pnlBySymbol.values))
  }

  /// Backend share scope: the selected portfolio's id, or every actual portfolio.
  var shareScope: String {
    guard let id = selectedPortfolioListId, !id.isEmpty else { return "all" }
    return id
  }
  private(set) var sectorExposure: PortfolioSectorExposureResponse?
  private(set) var portfolioLists: [PortfolioListDTOResponse] = []
  var selectedPortfolioListId: String? {
    didSet {
      // What failed for the list the user left says nothing about this one.
      guard selectedPortfolioListId != oldValue else { return }
      reloadFailed = false
      performanceReloadFailed = false
      missedLiveRefreshes = 0
    }
  }
  private(set) var isShowingAllLists: Bool = false
  private(set) var targetAlertsBySymbol: [String: TargetResponse] = [:]
  private(set) var isSavingTargetAlert = false
  private(set) var liveQuotes: [String: QuoteResponse] = [:]
  /// Daily retail sentiment, keyed by normalized symbol. Same keying as
  /// `liveQuotes`, which is what lets rows join on it.
  private(set) var sentimentBySymbol: [String: SymbolSentiment] = [:]
  private(set) var portfolioSentiment: PortfolioSentimentResponse?
  private(set) var pnlBySymbol: [String: PnlBySymbol] = [:]
  /// The portfolio list `pnlBySymbol` was fetched for.
  @ObservationIgnored private var pnlListId: String?
  /// The stored value series behind the hero, and the list and range it was
  /// fetched for. The hero only draws a series under the range it asked for.
  private(set) var performance: PortfolioPerformanceResponse?
  private(set) var performanceKey: PerformanceKey?
  /// The range and list asked for last. Only its answer may land.
  @ObservationIgnored private var latestRequestedPerformanceKey: PerformanceKey?

  struct PerformanceKey: Hashable {
    let portfolioListId: String?
    let range: String
  }

  private let service: StockServicing
  private let marketDataService: MarketDataServicing
  @ObservationIgnored private var localStore: (any PortfolioLocalPersisting)?
  @ObservationIgnored private var hasLoadedOnce = false
  @ObservationIgnored private var isRefreshingLiveQuotes = false
  private(set) var nextCursor: String? = nil
  private(set) var isLoadingMore = false

  init(
    service: StockServicing,
    marketDataService: MarketDataServicing,
    localStore: (any PortfolioLocalPersisting)? = nil
  ) {
    self.service = service
    self.marketDataService = marketDataService
    self.localStore = localStore
  }

  convenience init() {
    self.init(
      service: Container.shared.stockService(),
      marketDataService: Container.shared.marketDataService()
    )
  }

  convenience init(service: StockServicing, localStore: (any PortfolioLocalPersisting)? = nil) {
    self.init(service: service, marketDataService: Container.shared.marketDataService(), localStore: localStore)
  }

  /// The performance series for `key`, or nil when it has not loaded (or failed).
  func performance(for key: PerformanceKey) -> PortfolioPerformanceResponse? {
    performanceKey == key ? performance : nil
  }

  /// Fetches the series for one list and range. A failure keeps the series it
  /// would have replaced (`refreshFailed`). Another list's or range's never stays:
  /// the hero then shows the live total and no change.
  func loadPerformance(_ key: PerformanceKey) async {
    latestRequestedPerformanceKey = key
    do {
      let response = try await service.fetchPortfolioPerformance(
        portfolioListId: key.portfolioListId,
        range: key.range
      )
      // Superseded by a newer range or list: leave the newer result alone.
      guard !Task.isCancelled, latestRequestedPerformanceKey == key else { return }
      performance = response
      performanceKey = key
      performanceReloadFailed = false
    } catch {
      // Cancellation can surface as URLError.cancelled, not CancellationError.
      // A late failure of an older request must not clear the newer series.
      guard !Task.isCancelled, latestRequestedPerformanceKey == key else { return }
      portfolioViewModelLogger.warning(
        "Portfolio performance load failed: \(error.localizedDescription, privacy: .public)"
      )
      performanceReloadFailed = performanceKey == key
      guard !performanceReloadFailed else { return }
      performance = nil
      performanceKey = nil
    }
  }

  func setModelContext(_ context: ModelContext) {
    self.localStore = SwiftDataPortfolioLocalStore(context: context)
  }

  func load(force: Bool = false) async {
    if !force, hasLoadedOnce { return }
    guard !isLoading else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    do {
      nextCursor = nil  // reset pagination state on load
      let lists = try await service.fetchPortfolioLists()
      portfolioLists = lists
      if !isShowingAllLists &&
          (selectedPortfolioListId == nil || !lists.contains(where: { $0.id == selectedPortfolioListId })) {
        selectedPortfolioListId = lists.first?.id
      }
      let listId = selectedPortfolioListId

      async let stocksTask = service.fetchPortfolio(portfolioListId: listId, limit: 50)
      async let summaryTask = service.fetchPortfolioSummary(portfolioListId: listId)
      // Price alerts are Pro-gated, so this call answers "Upgrade required." for
      // every free user. Letting it throw here failed the whole load and left
      // them staring at an error banner instead of their portfolio.
      let targetsTask = Task {
        await self.fetchTargetsSafely()
      }
      let sectorExposureTask = Task {
        await self.fetchPortfolioSectorExposureSafely(portfolioListId: listId)
      }
      let pnlTask = Task {
        await self.fetchPnlSafely(portfolioListId: listId)
      }
      let (stocksResult, summary) = try await (
        stocksTask,
        summaryTask
      )
      let targets = await targetsTask.value
      let (remoteStocks, fetchedNextCursor) = stocksResult
      let fullSnapshot = try await fetchCompletePortfolioSnapshot(
        firstPage: remoteStocks,
        nextCursor: fetchedNextCursor,
        portfolioListId: listId
      )
      await syncWithSwiftData(fullSnapshot.items, listId: listId)
      nextCursor = fullSnapshot.nextCursor
      self.sectorExposure = await sectorExposureTask.value
      let loadedPnl = await pnlTask.value
      // The headline and the rows change together.
      show(summary, for: listId)
      // Without its P/L a row can lose its value, so a lost one keeps the last.
      let keepsPnl = loadedPnl == nil && pnlListId == listId && !pnlBySymbol.isEmpty
      if !keepsPnl { setPnl(loadedPnl ?? [:], for: listId) }
      reloadFailed = keepsPnl && listId == selectedPortfolioListId
      missedLiveRefreshes = 0
      targetAlertsBySymbol = Self.makeTargetAlertsBySymbol(targets)

      // Seed live quotes so row metrics + the 20s refresh timer have symbols to poll.
      trackedSymbols = Set(fullSnapshot.items.map { Self.normalizedSymbol($0.symbol) }.filter { !$0.isEmpty })
      await fetchAndMergeQuotes(for: Array(trackedSymbols))
      // Sentiment is a daily aggregate, so it is fetched once per load and
      // deliberately left off the 20s quote timer.
      await fetchSentiment(for: Array(trackedSymbols))

      hasLoadedOnce = true
    } catch {
      guard currentSummary != nil else {
        errorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to load portfolio."
        return
      }
      portfolioViewModelLogger.warning(
        "Portfolio refresh failed: \(error.localizedDescription, privacy: .public)"
      )
      // A refresh that was cancelled did not fail.
      if !Task.isCancelled { reloadFailed = true }
    }
  }

  private func show(_ summary: PortfolioSummaryResponse, for listId: String?) {
    cashBalance = extractCashBalance(from: summary)
    self.summary = summary
    summaryListId = listId
    summaryRevision += 1
  }

  private func setPnl(_ pnl: [String: PnlBySymbol], for listId: String?) {
    pnlBySymbol = pnl
    pnlListId = listId
  }

  /// The 20-second refresh: quotes, P/L and summary of the holdings on screen.
  /// The rows and the headline are of one moment, so when either half is
  /// missing nothing is replaced. `refreshFailed` says so after a few in a row.
  func refreshLiveQuotes() async {
    guard !isRefreshingLiveQuotes else { return }
    let symbols = symbolsForQuoteRefresh()
    guard !symbols.isEmpty else { return }
    isRefreshingLiveQuotes = true
    defer { isRefreshingLiveQuotes = false }

    let listId = selectedPortfolioListId
    let revision = summaryRevision
    async let quotesTask = fetchQuotes(for: symbols)
    async let pnlTask = fetchPnlSafely(portfolioListId: listId)
    async let summaryTask = try? service.fetchPortfolioSummary(portfolioListId: listId)
    let (quotes, pnl, summary) = await (quotesTask, pnlTask, summaryTask)

    // Another list was chosen, or a load or an edit has brought newer figures.
    guard listId == selectedPortfolioListId, revision == summaryRevision else { return }
    // Without any P/L the rows are priced by the quotes.
    let hasRows = pnl != nil || (pnlBySymbol.isEmpty && quotes != nil)
    guard let summary, hasRows else {
      // A cancelled refresh did not fail, and without a total there are no last values.
      if !Task.isCancelled, currentSummary != nil { missedLiveRefreshes += 1 }
      return
    }
    if let quotes { merge(quotes) }
    if let pnl { setPnl(pnl, for: listId) }
    show(summary, for: listId)
    // The series was not fetched, so `performanceReloadFailed` stays.
    reloadFailed = false
    missedLiveRefreshes = 0
  }

  /// Symbols currently shown in the portfolio (kept for quote refresh even before first batch returns).
  @ObservationIgnored private var trackedSymbols: Set<String> = []

  private func symbolsForQuoteRefresh() -> [String] {
    if !trackedSymbols.isEmpty {
      return Array(trackedSymbols)
    }
    return Array(liveQuotes.keys)
  }

  private func fetchAndMergeQuotes(for symbols: [String]) async {
    if let quotes = await fetchQuotes(for: symbols) { merge(quotes) }
  }

  private func merge(_ quotes: [QuoteResponse]) {
    var next = liveQuotes
    for quote in quotes {
      next[Self.normalizedSymbol(quote.symbol)] = quote
    }
    liveQuotes = next
  }

  /// Nil when the call failed or there was nothing to ask for.
  private func fetchQuotes(for symbols: [String]) async -> [QuoteResponse]? {
    let cleaned = symbols
      .map { Self.normalizedSymbol($0) }
      .filter { !$0.isEmpty }
    guard !cleaned.isEmpty else { return nil }

    do {
      return try await marketDataService.fetchQuoteBatch(symbols: cleaned).quotes
    } catch {
      portfolioViewModelLogger.warning(
        "Quote refresh failed: \(error.localizedDescription, privacy: .public)"
      )
      return nil
    }
  }

  /// Loads badge data and the portfolio roll-up.
  ///
  /// Never surfaces an error: sentiment decorates a screen that must render
  /// either way, and a failed fetch is indistinguishable to the reader from a
  /// symbol nobody is talking about.
  private func fetchSentiment(for symbols: [String]) async {
    let cleaned = symbols
      .map { Self.normalizedSymbol($0) }
      .filter { !$0.isEmpty }
    guard !cleaned.isEmpty else {
      sentimentBySymbol = [:]
      portfolioSentiment = nil
      return
    }

    let client = Container.shared.insightsHTTPClient()

    do {
      sentimentBySymbol = try await client.getSymbolSentiment(symbols: cleaned)
    } catch {
      portfolioViewModelLogger.warning(
        "fetchSentiment batch failed: \(error.localizedDescription, privacy: .public)"
      )
    }

    do {
      portfolioSentiment = try await client.getPortfolioSentiment(
        portfolioListId: selectedPortfolioListId
      )
    } catch {
      portfolioViewModelLogger.warning(
        "fetchSentiment rollup failed: \(error.localizedDescription, privacy: .public)"
      )
    }
  }

  func sentiment(for symbol: String) -> SymbolSentiment? {
    sentimentBySymbol[Self.normalizedSymbol(symbol)]
  }

  func pnl(for symbol: String) -> PnlBySymbol? {
    pnlBySymbol[Self.normalizedSymbol(symbol)]
  }

  /// Price alerts are a Pro feature, so a free account gets "Upgrade required."
  /// here. That must not take the rest of the portfolio down with it.
  private func fetchTargetsSafely() async -> [TargetResponse] {
    do {
      return try await service.fetchTargets(symbol: nil)
    } catch {
      portfolioViewModelLogger.warning("Failed to fetch target alerts: \(error.localizedDescription, privacy: .public)")
      return []
    }
  }

  /// Nil when the call failed; empty when there is no P/L.
  private func fetchPnlSafely(portfolioListId: String?) async -> [String: PnlBySymbol]? {
    do {
      let response = try await service.fetchPnl(portfolioListId: portfolioListId)
      var mapped: [String: PnlBySymbol] = [:]
      for item in response.items {
        mapped[Self.normalizedSymbol(item.symbol)] = item
      }
      return mapped
    } catch {
      portfolioViewModelLogger.warning("Failed to fetch P&L: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func syncWithSwiftData(_ remoteStocks: [StockResponse], listId: String?) async {
    guard let localStore else { return }

    do {
      try localStore.reconcile(with: remoteStocks, in: listId)
    } catch {
      portfolioViewModelLogger.error(
        "SwiftData portfolio sync failed: \(error.localizedDescription, privacy: .public)"
      )
      errorMessage = "Couldn't update your cached portfolio. Pull to refresh to try again."
    }
  }

  private func fetchCompletePortfolioSnapshot(
    firstPage: [StockResponse],
    nextCursor: String?,
    portfolioListId: String?
  ) async throws -> (items: [StockResponse], nextCursor: String?) {
    var items = firstPage
    var cursor = nextCursor
    var seenCursors = Set<String>()

    while let currentCursor = cursor, !currentCursor.isEmpty {
      guard seenCursors.insert(currentCursor).inserted else {
        throw PortfolioPaginationError.repeatedCursor
      }

      let (pageItems, newCursor) = try await service.fetchPortfolio(
        portfolioListId: portfolioListId,
        cursor: currentCursor,
        limit: 50
      )
      items.append(contentsOf: pageItems)
      cursor = newCursor
    }

    return (items, cursor)
  }

  func loadMoreIfAvailable() async {
    guard !isLoadingMore, let cursor = nextCursor else { return }
    isLoadingMore = true
    defer { isLoadingMore = false }
    do {
      let (items, newCursor) = try await service.fetchPortfolio(portfolioListId: selectedPortfolioListId, cursor: cursor, limit: 50)
      if let localStore {
        for item in items {
          try localStore.upsert(item, in: selectedPortfolioListId)
        }
      }
      nextCursor = newCursor
      let newSymbols = items.map { Self.normalizedSymbol($0.symbol) }.filter { !$0.isEmpty }
      trackedSymbols.formUnion(newSymbols)
      await fetchAndMergeQuotes(for: newSymbols)
    } catch {
      portfolioViewModelLogger.error("Load more failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Gains / weight sorts need the full portfolio, not just the first page.
  func loadAllPagesForSortIfNeeded() async {
    while nextCursor != nil {
      let before = nextCursor
      await loadMoreIfAvailable()
      if nextCursor == before { break }
    }
  }

  @discardableResult
  func delete(id: String) async -> Bool {
    guard !isDeletingStock else { return false }
    isDeletingStock = true
    errorMessage = nil
    defer { isDeletingStock = false }

    do {
      try await service.delete(id: id)

      try localStore?.delete(id: id)

      if editingStock?.id == id {
        editingStock = nil
      }
      await refreshPortfolioSummary()
      NotificationCenter.default.post(name: .portfolioDataDidChange, object: nil)
      return true
    } catch {
      errorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to delete stock."
      return false
    }
  }

  func beginEdit(_ stock: StockResponse) {
    editingStock = stock
  }

  func saveEdit(_ updated: StockResponse) async -> Bool {
    guard !isSaving else { return false }
    isSaving = true
    defer { isSaving = false }

    do {
      let saved = try await service.updateStock(
        updated,
        portfolioListId: selectedPortfolioListId
      )

      try localStore?.upsert(saved, in: selectedPortfolioListId)

      editingStock = nil
      await refreshPortfolioSummary()
      NotificationCenter.default.post(name: .portfolioDataDidChange, object: nil)
      return true
    } catch {
      errorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to update stock."
      return false
    }
  }

  func saveNewPosition(_ draft: AddPositionDraft) async -> String? {
    guard !isSaving else { return "Already saving." }

    let symbol = draft.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard !symbol.isEmpty,
      let shares = MoneyInputParser.parse(draft.shares),
      let buyPrice = MoneyInputParser.parse(draft.buyPrice)
    else {
      return "Enter valid symbol, shares, and buy price."
    }

    isSaving = true
    defer { isSaving = false }

    do {
      let saved = try await service.create(
        stock: StockRequest(
          symbol: symbol,
          shares: shares,
          buyPrice: buyPrice,
          buyDate: DateFormatter.yyyyMMdd.string(from: draft.buyDate),
          notes: draft.notes.isEmpty ? nil : draft.notes,
          category: draft.category
        ),
        portfolioListId: selectedPortfolioListId
      )

      try localStore?.upsert(saved, in: selectedPortfolioListId)

      await refreshPortfolioSummary()
      NotificationCenter.default.post(name: .portfolioDataDidChange, object: nil)
      notePositionAddedForReviewPrompt()
      return nil
    } catch {
      let message = (error as? LocalizedError)?.errorDescription ?? "Failed to create stock."
      errorMessage = message
      return message
    }
  }

  /// A hand-entered position is one of the success moments the review prompt counts.
  private func notePositionAddedForReviewPrompt() {
    let coordinator = Container.shared.reviewPromptCoordinator()
    Task {
      let userID = await Container.shared.authSessionStore().currentUserID
      guard !userID.isEmpty else { return }
      coordinator.recordSuccessfulAdd(.position, userID: userID)
    }
  }

  func targetAlert(for symbol: String) -> TargetResponse? {
    targetAlertsBySymbol[Self.normalizedSymbol(symbol)]
  }

  func saveTargetAlert(
    symbol: String,
    price: Double,
    direction: PortfolioTargetAlertDirection
  ) async -> String? {
    let normalizedSymbol = Self.normalizedSymbol(symbol)
    guard !normalizedSymbol.isEmpty else { return "Symbol is required." }
    guard price > 0 else { return "Enter a target price above 0." }
    guard !isSavingTargetAlert else { return "Already saving alert." }

    isSavingTargetAlert = true
    defer { isSavingTargetAlert = false }

    do {
      if let existing = targetAlertsBySymbol[normalizedSymbol] {
        try await service.deleteTarget(id: existing.id)
      }

      let created = try await service.createTarget(
        TargetRequest(
          symbol: normalizedSymbol,
          scenario: direction.scenario,
          targetPrice: price,
          targetDate: nil,
          rationale: "Portfolio alert for \(normalizedSymbol)"
        )
      )
      targetAlertsBySymbol[normalizedSymbol] = created
      // PostHog: Track price target alert set
      PostHogSDK.shared.capture("target_alert_set", properties: [
        "symbol": normalizedSymbol,
        "direction": direction.rawValue,
      ])
      return nil
    } catch {
      let message = (error as? LocalizedError)?.errorDescription ?? "Failed to save price alert."
      errorMessage = message
      return message
    }
  }

  func deleteTargetAlert(symbol: String) async -> String? {
    let normalizedSymbol = Self.normalizedSymbol(symbol)
    guard let existing = targetAlertsBySymbol[normalizedSymbol] else { return nil }
    guard !isSavingTargetAlert else { return "Already saving alert." }

    isSavingTargetAlert = true
    defer { isSavingTargetAlert = false }

    do {
      try await service.deleteTarget(id: existing.id)
      targetAlertsBySymbol.removeValue(forKey: normalizedSymbol)
      return nil
    } catch {
      let message = (error as? LocalizedError)?.errorDescription ?? "Failed to remove price alert."
      errorMessage = message
      return message
    }
  }

  private func refreshPortfolioSummary() async {
    let listId = selectedPortfolioListId
    do {
      async let summaryTask = service.fetchPortfolioSummary(portfolioListId: listId)
      let sectorExposureTask = Task { await fetchPortfolioSectorExposureSafely(portfolioListId: listId) }
      let summary = try await summaryTask
      let sectorExposure = await sectorExposureTask.value
      show(summary, for: listId)
      self.sectorExposure = sectorExposure
    } catch {
      portfolioViewModelLogger.error("Failed to refresh portfolio summary: \(error.localizedDescription, privacy: .public)")
    }
  }

  func selectPortfolioList(_ listId: String) async {
    isShowingAllLists = false
    guard selectedPortfolioListId != listId else { return }
    selectedPortfolioListId = listId
    hasLoadedOnce = false
    await load(force: true)
  }

  /// After an import into `listId`: follow the user to that list, unless they
  /// are looking at all lists (which already includes it) or are on it.
  func reloadAfterImport(into listId: String?) async {
    if !isShowingAllLists, let listId, !listId.isEmpty, listId != selectedPortfolioListId {
      await selectPortfolioList(listId)
    } else {
      await load(force: true)
    }
  }

  /// Handler for `.portfolioDataDidChange`: follows the portfolio the poster
  /// named (an import from Settings), or just reloads when it named none.
  func handlePortfolioDataChange(_ notification: Notification) async {
    await reloadAfterImport(into: notification.importedPortfolioListId)
  }

  func selectAllLists() async {
    guard !isShowingAllLists else { return }
    isShowingAllLists = true
    selectedPortfolioListId = nil
    hasLoadedOnce = false
    await load(force: true)
  }

  func createPortfolioList(name: String) async -> String? {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "List name is required." }
    do {
      let created = try await service.createPortfolioList(name: normalized)
      selectedPortfolioListId = created.id
      hasLoadedOnce = false
      await load(force: true)
      // PostHog: Track portfolio list created. The name is user-typed text, so it stays out.
      PostHogSDK.shared.capture("portfolio_list_created")
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func renamePortfolioList(id: String, name: String) async -> String? {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "List name is required." }
    do {
      _ = try await service.updatePortfolioList(id: id, name: normalized)
      hasLoadedOnce = false
      await load(force: true)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func deletePortfolioList(id: String) async -> String? {
    do {
      try await service.deletePortfolioList(id: id)
      if selectedPortfolioListId == id {
        selectedPortfolioListId = nil
      }
      hasLoadedOnce = false
      await load(force: true)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  private func extractCashBalance(from summary: PortfolioSummaryResponse) -> Double {
    let reflected = Mirror(reflecting: summary)
      .children
      .first(where: { $0.label == "cashBalance" })?
      .value as? Double
    let allocationCash = summary.allocation
      .first(where: { $0.symbol.uppercased() == "CASH" })?
      .value ?? 0

    if let reflected, reflected > 0 {
      return reflected
    }
    if allocationCash > 0 {
      return allocationCash
    }
    return max(0, reflected ?? 0)
  }

  static func normalizedSymbol(_ symbol: String) -> String {
    symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
  }

  private static func makeTargetAlertsBySymbol(_ targets: [TargetResponse]) -> [String: TargetResponse] {
    var mapped: [String: TargetResponse] = [:]
    for target in targets {
      let symbol = normalizedSymbol(target.symbol)
      guard !symbol.isEmpty else { continue }
      mapped[symbol] = target
    }
    return mapped
  }

  private func fetchPortfolioSectorExposureSafely(portfolioListId: String?) async -> PortfolioSectorExposureResponse? {
    do {
      return try await service.fetchPortfolioSectorExposure(portfolioListId: portfolioListId)
    } catch {
      if Self.isSectorExposureNotFound(error) {
        portfolioViewModelLogger.warning("Sector exposure endpoint is unavailable (\(error.localizedDescription, privacy: .public))")
      } else {
        portfolioViewModelLogger.warning("Failed to fetch sector exposure: \(error.localizedDescription, privacy: .public)")
      }
      return nil
    }
  }

  private static func isSectorExposureNotFound(_ error: Error) -> Bool {
    if let stockError = error as? StockHTTPClient.Error,
       case .invalidStatus(404) = stockError {
      return true
    }
    if let httpError = error as? any HTTPClientError, httpError.statusCode == 404 {
      return true
    }
    return false
  }
}

@MainActor
protocol PortfolioLocalPersisting {
  func reconcile(with remoteStocks: [StockResponse], in portfolioListId: String?) throws
  func upsert(_ stock: StockResponse, in portfolioListId: String?) throws
  func delete(id: String) throws
}

@MainActor
struct SwiftDataPortfolioLocalStore: PortfolioLocalPersisting {
  private let modelContext: ModelContext
  private let ownerUserId: String

  init(context: ModelContext, ownerUserId: String = LocalCacheScope.currentOwnerUserId) {
    self.modelContext = context
    self.ownerUserId = ownerUserId
  }

  func reconcile(with remoteStocks: [StockResponse], in portfolioListId: String?) throws {
    guard !ownerUserId.isEmpty else { return }
    do {
      try incrementalReconcile(with: remoteStocks, in: portfolioListId)
    } catch {
      // A single bad row must not discard the whole remote batch: rebuild the
      // scope from scratch instead of leaving the stale cache in place.
      modelContext.rollback()
      try rebuildScope(with: remoteStocks, in: portfolioListId)
    }
  }

  private func incrementalReconcile(with remoteStocks: [StockResponse], in portfolioListId: String?) throws {
    let remoteIds = remoteStocks.map(\.id)
    let listId = portfolioListId ?? ""

    try deleteLegacyRows()

    let staleDescriptor: FetchDescriptor<SDPortfolioStock>
    if remoteIds.isEmpty {
      staleDescriptor = FetchDescriptor<SDPortfolioStock>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && (local.portfolioListId ?? "") == listId
        }
      )
    } else {
      staleDescriptor = FetchDescriptor<SDPortfolioStock>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && (local.portfolioListId ?? "") == listId && !remoteIds.contains(local.id)
        }
      )
    }

    let staleRows = try modelContext.fetch(staleDescriptor)
    staleRows.forEach(modelContext.delete)

    let existingById: [String: SDPortfolioStock]
    if remoteIds.isEmpty {
      existingById = [:]
    } else {
      let touchedDescriptor = FetchDescriptor<SDPortfolioStock>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && remoteIds.contains(local.id)
        }
      )
      let touchedRows = try modelContext.fetch(touchedDescriptor)
      existingById = Dictionary(uniqueKeysWithValues: touchedRows.map { ($0.id, $0) })
    }

    for remote in remoteStocks {
      if let local = existingById[remote.id] {
        local.update(from: remote)
        local.ownerUserId = ownerUserId
        local.portfolioListId = listId
      } else {
        let local = SDPortfolioStock(from: remote)
        local.ownerUserId = ownerUserId
        local.portfolioListId = listId
        modelContext.insert(local)
      }
    }

    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  /// Recovery path: wipe every row that could conflict with the remote batch
  /// (same list scope, or same unique id anywhere) and reinsert fresh.
  private func rebuildScope(with remoteStocks: [StockResponse], in portfolioListId: String?) throws {
    let remoteIds = remoteStocks.map(\.id)
    let listId = portfolioListId ?? ""

    try deleteLegacyRows()

    let conflictingDescriptor = FetchDescriptor<SDPortfolioStock>(
      predicate: #Predicate { local in
        (local.ownerUserId == ownerUserId && (local.portfolioListId ?? "") == listId)
          || remoteIds.contains(local.id)
      }
    )
    let conflictingRows = try modelContext.fetch(conflictingDescriptor)
    conflictingRows.forEach(modelContext.delete)

    for remote in remoteStocks {
      let local = SDPortfolioStock(from: remote)
      local.ownerUserId = ownerUserId
      local.portfolioListId = listId
      modelContext.insert(local)
    }

    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  func upsert(_ stock: StockResponse, in portfolioListId: String?) throws {
    guard !ownerUserId.isEmpty else { return }
    try deleteLegacyRows()
    let id = stock.id
    let listId = portfolioListId ?? ""
    let descriptor = FetchDescriptor<SDPortfolioStock>(
      predicate: #Predicate { $0.ownerUserId == ownerUserId && $0.id == id }
    )
    if let existing = try modelContext.fetch(descriptor).first {
      existing.update(from: stock)
      existing.ownerUserId = ownerUserId
      existing.portfolioListId = listId
    } else {
      let local = SDPortfolioStock(from: stock)
      local.ownerUserId = ownerUserId
      local.portfolioListId = listId
      modelContext.insert(local)
    }
    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  func delete(id: String) throws {
    guard !ownerUserId.isEmpty else { return }
    let descriptor = FetchDescriptor<SDPortfolioStock>(
      predicate: #Predicate { $0.ownerUserId == ownerUserId && $0.id == id }
    )
    if let existing = try modelContext.fetch(descriptor).first {
      modelContext.delete(existing)
    }
    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  private func deleteLegacyRows() throws {
    let descriptor = FetchDescriptor<SDPortfolioStock>(
      predicate: #Predicate { $0.ownerUserId == nil }
    )
    let rows = try modelContext.fetch(descriptor)
    rows.forEach(modelContext.delete)
  }
}
