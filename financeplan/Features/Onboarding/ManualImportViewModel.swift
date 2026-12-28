import Combine
import Foundation
import Factory
import StockPlanShared

@MainActor
final class ManualImportViewModel: ObservableObject {
  nonisolated deinit {}

  @Published var entries: [ManualEntry] = [ManualEntry()]
  private let bulkCreateStocks: ([StockRequest]) async throws -> BulkStockResponse

  init(stockService: any StockServicing = Container.shared.stockService()) {
    self.bulkCreateStocks = { requests in
      try await stockService.bulkCreate(stocks: requests)
    }
  }

  init(
    bulkCreateStocks: @escaping ([StockRequest]) async throws -> BulkStockResponse
  ) {
    self.bulkCreateStocks = bulkCreateStocks
  }

  func addRow() { entries.append(ManualEntry()) }
  func removeRows(at offsets: IndexSet) {
    for index in offsets.sorted(by: >) {
      entries.remove(at: index)
    }
  }

  /// The rows that can be imported as they stand.
  func buildPositions(locale: Locale = .current) -> [ImportedPosition] {
    entries.compactMap { entry in
      let symbol = entry.symbol.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).uppercased()
      guard !symbol.isEmpty else { return nil }
      guard let numbers = try? Self.numbers(of: entry, locale: locale), numbers.quantity > 0 else { return nil }
      return ImportedPosition(symbol: symbol, quantity: numbers.quantity, price: numbers.price)
    }
  }

  /// A number not filled in counts as 0, as its placeholder shows.
  private static func numbers(of entry: ManualEntry, locale: Locale) throws -> (quantity: Double, price: Double) {
    func value(_ text: String) throws -> Double {
      try MoneyInputParser.optional(text) { MoneyInputParser.parseSigned($0, locale: locale) } ?? 0
    }
    return try (value(entry.quantity), value(entry.price))
  }

  /// Imports every filled-in row, or nothing at all when a number in one of
  /// them cannot be read.
  func importEntries(locale: Locale = .current) async throws -> [ImportedPosition] {
    for entry in entries {
      _ = try Self.numbers(of: entry, locale: locale)
    }
    let positions = buildPositions(locale: locale)
    try await importPositions(positions)
    return positions
  }

  func importPositions(
    _ positions: [ImportedPosition],
    buyDate: String = DateFormatter.yyyyMMdd.string(from: Date())
  ) async throws {
    let requests = positions.map { position in
      StockRequest(
        symbol: position.symbol,
        shares: position.quantity,
        buyPrice: position.price,
        buyDate: buyDate,
        notes: ""
      )
    }

    _ = try await bulkCreateStocks(requests)
  }
}
