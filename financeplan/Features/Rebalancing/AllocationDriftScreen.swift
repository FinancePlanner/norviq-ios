import Factory
import Observation
import StockPlanShared
import SwiftUI

/// Finds the portfolio a drift alert belongs to: the alert carries only its id.
@MainActor @Observable
final class AllocationDriftViewModel {
  nonisolated deinit {}

  enum State {
    case loading
    case loaded(Portfolio)
    /// The alert names no portfolio, or one the user can no longer see.
    case notFound
    case failed(String)
  }

  private(set) var state: State = .loading
  @ObservationIgnored private let portfolioID: String?
  @ObservationIgnored private let fetch: () async throws -> [Portfolio]

  init(
    portfolioID: String?,
    fetch: @escaping () async throws -> [Portfolio] = {
      try await Container.shared.portfolioReportingService().portfolios()
    }
  ) {
    self.portfolioID = portfolioID
    self.fetch = fetch
  }

  /// Back to the loading view, whose task calls `load()`.
  func retry() {
    state = .loading
  }

  func load() async {
    do {
      let portfolios = try await fetch()
      state = portfolios.first { $0.id == portfolioID }.map(State.loaded) ?? .notFound
    } catch is CancellationError {
      return
    } catch {
      state = .failed(error.localizedDescription)
    }
  }
}

/// Where a drift alert opens: the portfolio's targets and drift.
struct AllocationDriftScreen: View {
  @State private var model: AllocationDriftViewModel

  init(portfolioID: String?) {
    _model = State(initialValue: AllocationDriftViewModel(portfolioID: portfolioID))
  }

  var body: some View {
    switch model.state {
    case .loading:
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .vigilScreenBackground()
        .vigilNavigationTitle("Rebalancing")
        .task { await model.load() }
    case let .loaded(portfolio):
      RebalancingScreen(portfolio: portfolio)
    case .notFound:
      PortfolioWorkspaceScreen()
    case let .failed(message):
      ErrorRetryView(message: message) { model.retry() }
        .vigilScreenBackground()
        .vigilNavigationTitle("Rebalancing")
    }
  }
}
