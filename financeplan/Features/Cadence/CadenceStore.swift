import Factory
import Foundation
import Observation
import StockPlanShared

/// Whether Cadence is on for this account, plus the zones fetched this
/// session. One shared instance; `reset()` runs on sign-out so the next
/// account never sees the previous one's answer or zones.
@MainActor
@Observable
final class CadenceStore {
  nonisolated deinit {}

  enum Availability: Equatable {
    /// Not loaded yet, or the last load failed for a reason other than 404.
    case unknown
    case available
    /// The server answered 404: Cadence is off, or this account is not on
    /// the allowlist.
    case unavailable
  }

  private(set) var availability: Availability = .unknown
  var errorMessage: String?

  /// How long an answer is reused. The sweep runs every 6 hours; an app
  /// left open for days must not keep showing an old zone.
  static let cacheTTL: TimeInterval = 3600

  /// Bumped by `invalidate()`; views key their loads on it to refetch.
  private(set) var generation = 0

  /// Bumped by `reset()` and `invalidate()`: an answer fetched under an
  /// older epoch (another account, or before a refresh) is not cached.
  private var epoch = 0

  /// When the probe last answered. An old answer is asked again, so an
  /// allowlist change reaches a running app.
  private var probedAt: Date?

  /// True until the probe has answered within `cacheTTL`.
  var needsProbe: Bool {
    guard availability != .unknown, let probedAt else { return true }
    return !isFresh(probedAt)
  }

  private let service: any CadenceServicing
  private let now: () -> Date
  private let defaults: UserDefaults
  private static let wasAvailableKey = "cadence.wasAvailable"
  private var details: [String: (value: CadenceStockDetailDTO, fetched: Date)] = [:]
  private var lists: [CadenceListScope: (value: [CadenceListItemDTO], fetched: Date)] = [:]

  init(
    service: any CadenceServicing = Container.shared.cadenceService(),
    now: @escaping () -> Date = Date.init,
    defaults: UserDefaults = .standard
  ) {
    self.service = service
    self.now = now
    self.defaults = defaults
  }

  private func isFresh(_ fetched: Date) -> Bool {
    now().timeIntervalSince(fetched) < Self.cacheTTL
  }

  var isAvailable: Bool { availability == .available }

  /// Whether Wealth shows its Cadence segment. Until the probe answers, or
  /// when it fails, the last answer for this account stands, so the segment
  /// doesn't pop in at every launch.
  var showsSegment: Bool {
    switch availability {
    case .available: true
    case .unavailable: false
    case .unknown: defaults.bool(forKey: Self.wasAvailableKey)
    }
  }

  /// The probe in flight, shared by every caller. Unstructured on purpose: a
  /// screen that goes away cancels its own wait, not the probe others await.
  private var loadTask: Task<Void, Never>?
  private var loadTaskID: UUID?

  func load() async {
    if let loadTask {
      await loadTask.value
      return
    }
    let id = UUID()
    let task = Task {
      await performLoad()
      // A reset may have started another probe meanwhile; leave its handle.
      if loadTaskID == id { loadTask = nil }
    }
    loadTask = task
    loadTaskID = id
    await task.value
  }

  private func performLoad() async {
    do {
      try await service.status()
      // Signed out while the probe was in flight: its answer was for the
      // previous account.
      if Task.isCancelled { return }
      availability = .available
      defaults.set(true, forKey: Self.wasAvailableKey)
      probedAt = now()
      errorMessage = nil
    } catch {
      if Task.isCancelled || Self.isCancellation(error) { return }
      if Self.isFeatureOff(error) {
        turnOff()
      } else {
        errorMessage = error.localizedDescription
      }
    }
  }

  /// One symbol's zones, reused for `cacheTTL` unless `refresh`. A
  /// pending answer is never kept: the next sweep may cover the symbol.
  func detail(for symbol: String, refresh: Bool = false) async throws -> CadenceStockDetailDTO {
    let key = symbol.uppercased()
    if !refresh, let cached = details[key], isFresh(cached.fetched) { return cached.value }
    let started = epoch
    let detail: CadenceStockDetailDTO
    do {
      detail = try await service.detail(symbol: key)
    } catch {
      if Self.isFeatureOff(error), started == epoch { turnOff() }
      throw error
    }
    guard started == epoch else { return detail }
    if detail.status == "pending" {
      details[key] = nil
    } else {
      details[key] = (detail, now())
    }
    return detail
  }

  /// The holdings or watchlist zones, reused for `cacheTTL` unless `refresh`.
  func zones(scope: CadenceListScope, refresh: Bool = false) async throws -> [CadenceListItemDTO] {
    if !refresh, let cached = lists[scope], isFresh(cached.fetched) { return cached.value }
    let started = epoch
    let items: [CadenceListItemDTO]
    do {
      items = try await service.zones(scope: scope)
    } catch {
      if Self.isFeatureOff(error), started == epoch { turnOff() }
      throw error
    }
    guard started == epoch else { return items }
    lists[scope] = (items, now())
    return items
  }

  /// Forget every fetched zone (pull to refresh, a watchlist change) and
  /// tell views keyed on `generation` to load again.
  func invalidate() {
    details = [:]
    lists = [:]
    epoch += 1
    generation += 1
  }

  /// The server answered 404: Cadence is off for this account. Every entry
  /// point hides, and the cached zones go.
  private func turnOff() {
    availability = .unavailable
    defaults.removeObject(forKey: Self.wasAvailableKey)
    probedAt = now()
    details = [:]
    lists = [:]
    errorMessage = nil
  }

  func reset() {
    loadTask?.cancel()
    loadTask = nil
    loadTaskID = nil
    availability = .unknown
    defaults.removeObject(forKey: Self.wasAvailableKey)
    probedAt = nil
    epoch += 1
    errorMessage = nil
    details = [:]
    lists = [:]
  }

  /// A request that stopped because its caller went away. Never shown.
  static func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if (error as? URLError)?.code == .cancelled { return true }
    if case .cancelled? = error as? CadenceHTTPClient.Error { return true }
    return false
  }

  /// Every Cadence route answers 404 while it is off for this account.
  static func isFeatureOff(_ error: any Error) -> Bool {
    (error as? any HTTPClientError)?.statusCode == 404
  }
}
