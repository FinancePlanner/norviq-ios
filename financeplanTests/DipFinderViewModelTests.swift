import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class DipFinderViewModelTests: XCTestCase {
  func testShowsTheListAndThenTheNewerOne() async {
    let service = HeldDipsService()
    let viewModel = DipFinderViewModel(service: service)
    await service.answer(.success(list("2026-12-17"))) { await viewModel.load() }
    XCTAssertEqual(viewModel.list?.asOf, "2026-12-17")
    await service.answer(.success(list("2026-12-18"))) { await viewModel.load() }
    XCTAssertEqual(viewModel.list?.asOf, "2026-12-18")
    XCTAssertFalse(viewModel.failed)
  }

  func testAFailedRefreshKeepsTheList() async {
    let service = HeldDipsService()
    let viewModel = DipFinderViewModel(service: service)
    await service.answer(.success(list("2026-12-17"))) { await viewModel.load() }
    await service.answer(.failure(URLError(.timedOut))) { await viewModel.load() }
    XCTAssertTrue(viewModel.failed)
    XCTAssertEqual(viewModel.list?.asOf, "2026-12-17")
    await service.answer(.success(list("2026-12-18"))) { await viewModel.load() }
    XCTAssertFalse(viewModel.failed)
  }

  func testACancelledLoadIsNotAFailure() async {
    let service = HeldDipsService()
    let viewModel = DipFinderViewModel(service: service)
    for error in [URLError(.cancelled), CancellationError()] as [any Error] {
      await service.answer(.failure(error)) { await viewModel.load() }
      XCTAssertFalse(viewModel.failed)
    }
  }

  func testAnOlderAnswerNeverReplacesANewerOne() async {
    let service = HeldDipsService()
    let viewModel = DipFinderViewModel(service: service)
    let first = Task { await viewModel.load() }
    await service.waitForCalls(1)
    let second = Task { await viewModel.load() }
    await service.waitForCalls(2)

    service.finish(1, .success(list("2026-12-18")))
    await second.value
    service.finish(0, .success(list("2026-12-17")))
    await first.value
    XCTAssertEqual(viewModel.list?.asOf, "2026-12-18")

    let third = Task { await viewModel.load() }
    await service.waitForCalls(3)
    let fourth = Task { await viewModel.load() }
    await service.waitForCalls(4)
    service.finish(3, .success(list("2026-12-20")))
    await fourth.value
    service.finish(2, .failure(URLError(.timedOut)))
    await third.value
    XCTAssertFalse(viewModel.failed, "An older failure says nothing about the newer list")
  }

  private func list(_ day: String) -> DipListDTO { DipListDTO(asOf: day, items: []) }
}

/// Holds every call until the test answers it, in any order.
@MainActor
private final class HeldDipsService: DipsServicing {
  nonisolated deinit {}

  private var calls: [CheckedContinuation<DipListDTO, any Error>?] = []
  private var waiters: [(count: Int, resume: CheckedContinuation<Void, Never>)] = []

  func holdings() async throws -> DipListDTO {
    try await withCheckedThrowingContinuation { continuation in
      calls.append(continuation)
      for waiter in waiters where waiter.count <= calls.count { waiter.resume.resume() }
      waiters.removeAll { $0.count <= calls.count }
    }
  }

  func waitForCalls(_ count: Int) async {
    guard calls.count < count else { return }
    await withCheckedContinuation { waiters.append((count, $0)) }
  }

  func finish(_ index: Int, _ result: Result<DipListDTO, any Error>) {
    calls[index]?.resume(with: result)
    calls[index] = nil
  }

  /// One load from start to end.
  func answer(
    _ result: Result<DipListDTO, any Error>, to load: @escaping @MainActor @Sendable () async -> Void
  ) async {
    let index = calls.count
    let task = Task { await load() }
    await waitForCalls(index + 1)
    finish(index, result)
    await task.value
  }
}
