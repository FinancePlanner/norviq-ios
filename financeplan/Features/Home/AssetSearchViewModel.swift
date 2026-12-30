import Factory
import Foundation
import Observation

@Observable @MainActor
final class AssetSearchViewModel {
  var query = ""
  private(set) var results: [AssetSearchResult] = []
  private(set) var isLoading = false
  /// The query `results` answer.
  private(set) var answered = ""
  var errorMessage: String?

  private let service: AssetSearchServicing
  private let includeReturns: Bool
  @ObservationIgnored private nonisolated(unsafe) var searchTask: Task<Void, Never>?

  init(service: AssetSearchServicing, includeReturns: Bool = true) {
    self.service = service
    self.includeReturns = includeReturns
  }

  convenience init(includeReturns: Bool = true) {
    self.init(service: Container.shared.assetSearchService(), includeReturns: includeReturns)
  }

  deinit {
    searchTask?.cancel()
  }

  func queryChanged() {
    searchTask?.cancel()

    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 2 else {
      results = []
      answered = ""
      errorMessage = nil
      isLoading = false
      return
    }

    searchTask = Task {
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled else { return }
      await search(trimmed)
    }
  }

  func searchNow() async {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    await search(trimmed)
  }

  private func search(_ query: String) async {
    guard query.count >= 2 else {
      results = []
      answered = ""
      errorMessage = nil
      return
    }

    isLoading = true
    errorMessage = nil

    // A search that a newer one replaced says nothing any more: its error is
    // "cancelled", and the newer one is still loading.
    do {
      let found = try await service.searchAssets(query: query, includeReturns: includeReturns)
      guard !Task.isCancelled else { return }
      results = found
      answered = query
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
    }
    isLoading = false
  }
}
