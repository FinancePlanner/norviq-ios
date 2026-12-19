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

  private let service: any CadenceServicing
  private var details: [String: CadenceStockDetailDTO] = [:]
  private var lists: [CadenceListScope: [CadenceListItemDTO]] = [:]

  init(service: any CadenceServicing = Container.shared.cadenceService()) {
    self.service = service
  }

  var isAvailable: Bool { availability == .available }

  /// The probe in flight, shared by every caller. Unstructured on purpose: a
  /// screen that goes away cancels its own wait, not the probe others await.
  private var loadTask: Task<Void, Never>?

  func load() async {
    if let loadTask {
      await loadTask.value
      return
    }
    let task = Task {
      await performLoad()
      loadTask = nil
    }
    loadTask = task
    await task.value
  }

  private func performLoad() async {
    do {
      try await service.status()
      // Signed out while the probe was in flight: its answer was for the
      // previous account.
      if Task.isCancelled { return }
      availability = .available
      errorMessage = nil
    } catch {
      if Task.isCancelled || Self.isCancellation(error) { return }
      if Self.isFeatureOff(error) {
        availability = .unavailable
        details = [:]
        lists = [:]
        errorMessage = nil
      } else {
        errorMessage = error.localizedDescription
      }
    }
  }

  /// One symbol's zones, fetched once per session unless `refresh`. A
  /// pending answer is never kept: the next sweep may cover the symbol.
  func detail(for symbol: String, refresh: Bool = false) async throws -> CadenceStockDetailDTO {
    let key = symbol.uppercased()
    if !refresh, let cached = details[key] { return cached }
    let detail = try await service.detail(symbol: key)
    if detail.status == "pending" {
      details[key] = nil
    } else {
      details[key] = detail
    }
    return detail
  }

  /// The holdings or watchlist zones, fetched once per session unless `refresh`.
  func zones(scope: CadenceListScope, refresh: Bool = false) async throws -> [CadenceListItemDTO] {
    if !refresh, let cached = lists[scope] { return cached }
    let items = try await service.zones(scope: scope)
    lists[scope] = items
    return items
  }

  func reset() {
    loadTask?.cancel()
    loadTask = nil
    availability = .unknown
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
