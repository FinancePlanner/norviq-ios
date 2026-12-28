import Foundation
import StockPlanShared

/// The budgets a scanned receipt is compared with. The planner's view model.
@MainActor
protocol ReceiptBudgetProviding {
  /// The currency of the month's budget, when it is known without asking.
  func knownBudgetCurrency(on date: Date) -> String?
  /// The same, asking the server when it is not known, or always when `fresh`.
  /// Nil without a budget. Throws when it could not be found out.
  func lookUpBudgetCurrency(on date: Date, fresh: Bool) async throws -> String?
  /// Changes a USD budget to `currency`, and returns what the budget is in now.
  func changeBudgetCurrency(on date: Date, to currency: String) async throws -> String?
}

@MainActor
protocol BudgetSnapshotServicing: Sendable {
  func getSnapshots(year: Int?, month: Int?) async throws -> [BudgetSnapshotResponse]
  func updateSnapshot(snapshotId: String, payload: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse
}

/// One month's budget, straight from the server.
@MainActor
struct MonthBudget {
  /// The server did not store the new currency.
  struct CurrencyNotChanged: Error {}

  let service: any BudgetSnapshotServicing

  func snapshot(on date: Date) async throws -> BudgetSnapshotResponse? {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
    guard let year = parts.year, let month = parts.month else { return nil }
    let prefix = String(format: "%04d-%02d-", year, month)
    return try await service.getSnapshots(year: year, month: month).first { $0.monthStart.hasPrefix(prefix) }
  }

  /// Amounts are not converted. The PATCH needs the month and the salary, and
  /// empties shares it is not sent, so they go back as they were just loaded.
  ///
  /// Only a budget in USD is changed. One already in `currency` was changed
  /// before, by a request whose answer was lost.
  func changeCurrency(on date: Date, to currency: String) async throws -> BudgetSnapshotResponse? {
    guard let budget = try await snapshot(on: date) else { return nil }
    guard MoneyFormatter.resolvedCode(budget.currencyCode) == "USD" else { return budget }
    let changed = try await service.updateSnapshot(
      snapshotId: budget.id,
      payload: BudgetSnapshotRequest(
        monthStart: budget.monthStart,
        netSalary: budget.netSalary,
        targetShares: budget.targetShares,
        currencyCode: currency
      )
    )
    guard MoneyFormatter.resolvedCode(changed.currencyCode) == currency else { throw CurrencyNotChanged() }
    return changed
  }
}

/// Throws `URLError(.timedOut)` when `work` takes longer than `limit`. `work` is
/// then cancelled, and not awaited, so it cannot hold the caller either way.
@MainActor
func withTimeLimit<Value: Sendable>(
  _ limit: Duration, _ work: @escaping @MainActor () async throws -> Value
) async throws -> Value {
  let (answers, first) = AsyncThrowingStream.makeStream(of: Value.self)
  let job = Task {
    do {
      first.yield(try await work())
    } catch {
      first.finish(throwing: error)
    }
  }
  let timer = Task {
    try await Task.sleep(for: limit)
    first.finish(throwing: URLError(.timedOut))
  }
  defer {
    job.cancel()
    timer.cancel()
  }
  for try await answer in answers { return answer }
  throw CancellationError()
}
