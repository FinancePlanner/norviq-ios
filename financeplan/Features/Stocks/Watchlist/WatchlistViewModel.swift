import Combine
import Factory
import Foundation
import OSLog
import PostHog
import StockPlanShared
import SwiftData

private let watchlistViewModelLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
  category: "WatchlistViewModel"
)

@MainActor
final class WatchlistViewModel: ObservableObject {
  nonisolated deinit {}

  @Published var isLoading = false
  @Published var isSaving = false
  @Published var errorMessage: String?

  @Published var isAddWatchlistPresented = false
  @Published var addWatchlistDraft = AddWatchlistDraft()
  @Published private(set) var watchlistLists: [WatchlistListDTOResponse] = []
  @Published var selectedWatchlistListId: String?
  @Published private(set) var liveQuotes: [String: QuoteResponse] = [:]
  /// Daily retail sentiment keyed by uppercased symbol, matching `liveQuotes`.
  @Published private(set) var sentimentBySymbol: [String: SymbolSentiment] = [:]
  @Published private(set) var watchlistSentiment: PortfolioSentimentResponse?

  private let service: StockServicing
  private let marketDataService: MarketDataServicing
  private var localStore: (any WatchlistLocalPersisting)?
  private var hasLoadedOnce = false
  private var isRefreshingLiveQuotes = false

  init(
    service: StockServicing,
    marketDataService: MarketDataServicing,
    localStore: (any WatchlistLocalPersisting)? = nil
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

  func setModelContext(_ context: ModelContext) {
    self.localStore = SwiftDataWatchlistLocalStore(context: context)
  }

  func load(force: Bool = false) async {
    if !force, hasLoadedOnce { return }
    guard !isLoading else { return }
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    do {
      let lists = try await service.fetchWatchlistLists()
      watchlistLists = lists
      if selectedWatchlistListId == nil || !lists.contains(where: { $0.id == selectedWatchlistListId }) {
        selectedWatchlistListId = lists.first?.id
      }

      let remoteItems = try await service.fetchWatchlist(watchlistListId: selectedWatchlistListId)
      await syncWithSwiftData(remoteItems, listId: selectedWatchlistListId)

      // Keep tracked symbols so the 20s refresh still works if a batch fails.
      trackedSymbols = Set(
        remoteItems
          .map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
          .filter { !$0.isEmpty }
      )
      await fetchAndMergeQuotes(for: Array(trackedSymbols), replace: true)
      // Daily aggregate: fetched once per load, deliberately not on the 20s
      // quote timer.
      await fetchSentiment(for: Array(trackedSymbols))

      hasLoadedOnce = true
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func syncWithSwiftData(_ remoteItems: [WatchlistItemResponse], listId: String?) async {
    guard let localStore else { return }
    do {
      try localStore.reconcile(with: remoteItems, in: listId)
    } catch {
      watchlistViewModelLogger.error("SwiftData watchlist sync failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// Loads badge data and the watchlist roll-up.
  ///
  /// Failures are logged, never surfaced: the watchlist must render either way,
  /// and a failed lookup looks the same to the reader as a quiet symbol.
  private func fetchSentiment(for symbols: [String]) async {
    let cleaned = symbols
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
      .filter { !$0.isEmpty }
    guard !cleaned.isEmpty else {
      sentimentBySymbol = [:]
      watchlistSentiment = nil
      return
    }

    let client = Container.shared.insightsHTTPClient()

    do {
      sentimentBySymbol = try await client.getSymbolSentiment(symbols: cleaned)
    } catch {
      watchlistViewModelLogger.warning(
        "watchlist sentiment batch failed: \(error.localizedDescription, privacy: .public)"
      )
    }

    do {
      watchlistSentiment = try await client.getWatchlistSentiment(
        watchlistListId: selectedWatchlistListId
      )
    } catch {
      watchlistViewModelLogger.warning(
        "watchlist sentiment rollup failed: \(error.localizedDescription, privacy: .public)"
      )
    }
  }

  func sentiment(for symbol: String) -> SymbolSentiment? {
    sentimentBySymbol[symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
  }

  private var trackedSymbols: Set<String> = []

  /// Refresh only live market quotes for watchlist symbols.
  func refreshLiveQuotes() async {
    guard !isRefreshingLiveQuotes else { return }
    let symbols = trackedSymbols.isEmpty ? Array(liveQuotes.keys) : Array(trackedSymbols)
    guard !symbols.isEmpty else { return }
    isRefreshingLiveQuotes = true
    defer { isRefreshingLiveQuotes = false }

    await fetchAndMergeQuotes(for: symbols, replace: false)
  }

  private func fetchAndMergeQuotes(for symbols: [String], replace: Bool) async {
    let cleaned = symbols
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
      .filter { !$0.isEmpty }
    guard !cleaned.isEmpty else {
      if replace { liveQuotes = [:] }
      return
    }

    do {
      let batch = try await marketDataService.fetchQuoteBatch(symbols: cleaned)
      var next: [String: QuoteResponse] = replace ? [:] : liveQuotes
      for quote in batch.quotes {
        next[quote.symbol.uppercased()] = quote
      }
      liveQuotes = next
    } catch {
      watchlistViewModelLogger.warning(
        "Watchlist quote batch failed: \(error.localizedDescription, privacy: .public)"
      )
      if replace {
        liveQuotes = [:]
      }
    }
  }

  func saveWatchlist(_ draft: AddWatchlistDraft) async -> String? {
    guard !isSaving else { return "Already saving." }
    isSaving = true
    defer { isSaving = false }

    do {
      let created = try await service.createWatchlistItem(
        WatchlistItemRequest(
          symbol: draft.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
          note: draft.note.isEmpty ? nil : draft.note,
          status: draft.status,
          nextReviewAt: nil
        ),
        watchlistListId: selectedWatchlistListId
      )

      try localStore?.upsert(created, in: selectedWatchlistListId)

      // PostHog: Track watchlist item added
      PostHogSDK.shared.capture("watchlist_item_added", properties: [
        "symbol": created.symbol,
      ])

      addWatchlistDraft = AddWatchlistDraft()
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func savePosition(
    from item: WatchlistItemResponse,
    draft: AddPositionDraft,
    portfolioListId: String?
  ) async -> String? {
    guard !isSaving else { return "Already saving." }
    guard let shares = MoneyInputParser.parse(draft.shares),
      let buyPrice = MoneyInputParser.parse(draft.buyPrice) else {
      return "Enter valid shares and buy price."
    }

    isSaving = true
    defer { isSaving = false }

    do {
      let request = StockRequest(
        symbol: draft.symbol.uppercased(),
        shares: shares,
        buyPrice: buyPrice,
        buyDate: DateFormatter.yyyyMMdd.string(from: draft.buyDate),
        notes: draft.notes.isEmpty ? nil : draft.notes
      )

      _ = try await service.create(stock: request, portfolioListId: portfolioListId)
      notePositionAddedForReviewPrompt()

      return nil
    } catch {
      return error.localizedDescription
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

  func removeFromWatchlist(_ item: WatchlistItemResponse) async {
    do {
      try await service.deleteWatchlistItem(id: item.id)

      try localStore?.delete(id: item.id)

      // PostHog: Track watchlist item removed
      PostHogSDK.shared.capture("watchlist_item_removed", properties: [
        "symbol": item.symbol,
      ])
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func selectWatchlistList(_ listId: String) async {
    guard selectedWatchlistListId != listId else { return }
    selectedWatchlistListId = listId
    hasLoadedOnce = false
    await load(force: true)
  }

  func createWatchlistList(name: String) async -> String? {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "Theme name is required." }
    do {
      let created = try await service.createWatchlistList(name: normalized)
      selectedWatchlistListId = created.id
      hasLoadedOnce = false
      await load(force: true)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func renameWatchlistList(id: String, name: String) async -> String? {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "Theme name is required." }
    do {
      _ = try await service.updateWatchlistList(id: id, name: normalized)
      hasLoadedOnce = false
      await load(force: true)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func deleteWatchlistList(id: String) async -> String? {
    do {
      try await service.deleteWatchlistList(id: id)
      if selectedWatchlistListId == id {
        selectedWatchlistListId = nil
      }
      hasLoadedOnce = false
      await load(force: true)
      return nil
    } catch {
      return error.localizedDescription
    }
  }
}

@MainActor
protocol WatchlistLocalPersisting {
  func reconcile(with remoteItems: [WatchlistItemResponse], in watchlistListId: String?) throws
  func upsert(_ item: WatchlistItemResponse, in watchlistListId: String?) throws
  func delete(id: String) throws
}

@MainActor
struct SwiftDataWatchlistLocalStore: WatchlistLocalPersisting {
  private let modelContext: ModelContext
  private let ownerUserId: String

  init(context: ModelContext, ownerUserId: String = LocalCacheScope.currentOwnerUserId) {
    self.modelContext = context
    self.ownerUserId = ownerUserId
  }

  func reconcile(with remoteItems: [WatchlistItemResponse], in watchlistListId: String?) throws {
    guard !ownerUserId.isEmpty else { return }
    let remoteIds = remoteItems.map(\.id)
    let listId = watchlistListId ?? ""

    try deleteLegacyRows()

    let staleDescriptor: FetchDescriptor<SDWatchlistItem>
    if remoteIds.isEmpty {
      staleDescriptor = FetchDescriptor<SDWatchlistItem>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && (local.watchlistListId ?? "") == listId
        }
      )
    } else {
      staleDescriptor = FetchDescriptor<SDWatchlistItem>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && (local.watchlistListId ?? "") == listId && !remoteIds.contains(local.id)
        }
      )
    }

    let staleRows = try modelContext.fetch(staleDescriptor)
    staleRows.forEach(modelContext.delete)

    let existingById: [String: SDWatchlistItem]
    if remoteIds.isEmpty {
      existingById = [:]
    } else {
      let touchedDescriptor = FetchDescriptor<SDWatchlistItem>(
        predicate: #Predicate { local in
          local.ownerUserId == ownerUserId && remoteIds.contains(local.id)
        }
      )
      let touchedRows = try modelContext.fetch(touchedDescriptor)
      existingById = Dictionary(uniqueKeysWithValues: touchedRows.map { ($0.id, $0) })
    }

    for remote in remoteItems {
      if let local = existingById[remote.id] {
        local.update(from: remote)
        local.ownerUserId = ownerUserId
        local.watchlistListId = listId
      } else {
        let local = SDWatchlistItem(from: remote)
        local.ownerUserId = ownerUserId
        local.watchlistListId = listId
        modelContext.insert(local)
      }
    }

    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  func upsert(_ item: WatchlistItemResponse, in watchlistListId: String?) throws {
    guard !ownerUserId.isEmpty else { return }
    try deleteLegacyRows()
    let id = item.id
    let listId = watchlistListId ?? ""
    let descriptor = FetchDescriptor<SDWatchlistItem>(
      predicate: #Predicate { $0.ownerUserId == ownerUserId && $0.id == id }
    )
    if let existing = try modelContext.fetch(descriptor).first {
      existing.update(from: item)
      existing.ownerUserId = ownerUserId
      existing.watchlistListId = listId
    } else {
      let local = SDWatchlistItem(from: item)
      local.ownerUserId = ownerUserId
      local.watchlistListId = listId
      modelContext.insert(local)
    }
    if modelContext.hasChanges {
      try modelContext.save()
    }
  }

  func delete(id: String) throws {
    guard !ownerUserId.isEmpty else { return }
    let descriptor = FetchDescriptor<SDWatchlistItem>(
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
    let descriptor = FetchDescriptor<SDWatchlistItem>(
      predicate: #Predicate { $0.ownerUserId == nil }
    )
    let rows = try modelContext.fetch(descriptor)
    rows.forEach(modelContext.delete)
  }
}
