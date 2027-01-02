import Factory
import Observation
import StockPlanShared

/// The stocks the Dip Finder lists. A failed refresh keeps what is on screen.
@MainActor
@Observable
final class DipFinderViewModel {
  nonisolated deinit {}

  private(set) var list: DipListDTO?
  /// The newest load failed.
  private(set) var failed = false

  private let service: any DipsServicing
  /// Loads can overlap (opening, a pull, "Try again"): an older answer never
  /// replaces a newer one.
  private var started = 0
  private var shown = 0

  init(service: any DipsServicing = Container.shared.dipsService()) {
    self.service = service
  }

  func load() async {
    started += 1
    let number = started
    do {
      let loaded = try await service.holdings()
      guard number > shown else { return }
      shown = number
      list = loaded
      failed = false
    } catch {
      guard number == started, !Task.isCancelled, !CadenceStore.isCancellation(error) else { return }
      failed = true
    }
  }
}
