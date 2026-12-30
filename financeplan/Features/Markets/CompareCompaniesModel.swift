import Factory
import Foundation
import UIKit

/// Two or three companies and the image the backend draws of them. What the
/// screen shows is the file that is shared.
@MainActor
@Observable
final class CompareCompaniesModel {
  nonisolated static let minimum = 2
  nonisolated static let maximum = 3

  struct Ready {
    let file: URL
    let preview: UIImage
    /// Sent with the image: its title and the page that anyone can open.
    let message: String
  }

  enum State {
    /// Fewer than two companies.
    case choosing
    case loading
    case ready(Ready)
    /// The backend has no complete figures for `symbol`, when it says which.
    case refused(symbol: String?)
    case failed(MarketShareModel.Failure)
  }

  private(set) var symbols: [String]
  private(set) var state = State.choosing

  var title: String { symbols.joined(separator: " vs ") }
  var isFull: Bool { symbols.count >= Self.maximum }

  private struct Request: Equatable {
    let symbols: [String]
    let language: String
  }

  private let service: any MarketShareServicing
  private let folder: URL
  private let now: () -> Date
  /// What `state` is about, and since when.
  @ObservationIgnored private var requested: Request?
  @ObservationIgnored private var loadedAt = Date.distantPast
  /// As long as the server lets an image be kept.
  private static let freshness: TimeInterval = 5 * 60

  init(
    symbols: [String] = [],
    service: any MarketShareServicing = Container.shared.marketShareService(),
    folder: URL = FileManager.default.temporaryDirectory.appending(path: "market-share"),
    now: @escaping () -> Date = { .now }
  ) {
    self.symbols = Self.comparable(symbols)
    self.service = service
    // Its own: another screen may load the same companies at another time, and
    // the server's file name is the same.
    self.folder = folder.appending(path: UUID().uuidString)
    self.now = now
  }

  // Not isolated: a synthesised isolated deinit can abort on iOS 18/26.
  nonisolated deinit {}

  /// A US stock symbol as the backend takes it, or nil for anything else.
  nonisolated static func symbol(_ raw: String) -> String? {
    let symbol = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacing("-", with: ".")
    return symbol.wholeMatch(of: /[A-Z]{1,6}(\.[A-Z]{1,2})?/) == nil ? nil : symbol
  }

  /// The page of a comparison on the web. It exists once the backend has made
  /// the image for a signed-in user, so whoever has the image has the page.
  nonisolated static func page(of symbols: [String], language: String) -> URL {
    let page = MarketBriefSharePayload.webBaseURL
      .appending(path: "compare/" + symbols.joined(separator: "-vs-").lowercased())
    guard language == AppLanguage.portuguesePortugal.rawValue else { return page }
    return page.appending(queryItems: [URLQueryItem(name: "lang", value: language)])
  }

  /// The companies of `raw` that an image can hold, in their order.
  nonisolated static func comparable(_ raw: [String]) -> [String] {
    var symbols: [String] = []
    for symbol in raw.compactMap(symbol) where !symbols.contains(symbol) && symbols.count < maximum {
      symbols.append(symbol)
    }
    return symbols
  }

  func add(_ symbol: String) {
    symbols = Self.comparable(symbols + [symbol])
  }

  func remove(_ symbol: String) {
    symbols.removeAll { $0 == symbol }
  }

  /// The search results that can still be added, each company once.
  func offered(_ results: [AssetSearchResult]) -> [AssetSearchResult] {
    var seen = Set(symbols)
    return results.compactMap { result in
      guard let symbol = Self.symbol(result.symbol), seen.insert(symbol).inserted else { return nil }
      return AssetSearchResult(symbol: symbol, name: result.name, exchange: result.exchange)
    }
  }

  /// Gets the image of the companies chosen now. The screen cancels it when
  /// they change; an answer that comes after that is dropped.
  /// True when there is something new to tell.
  @discardableResult
  func load(language: String) async -> Bool {
    let request = Request(symbols: symbols, language: language)
    // Back on the screen with the same companies: the image is still there.
    if request == requested, case .ready = state, now().timeIntervalSince(loadedAt) < Self.freshness { return false }
    requested = request
    guard symbols.count >= Self.minimum else {
      state = .choosing
      return false
    }
    state = .loading
    let outcome = await fetch(request)
    guard !Task.isCancelled, request == requested else { return false }
    state = outcome
    loadedAt = now()
    return true
  }

  private func fetch(_ request: Request) async -> State {
    do {
      let image = try await service.comparison(request.symbols, language: request.language)
      guard let preview = UIImage(data: image.data) else { return .failed(.notAnImage) }
      // The same companies in another language have the same file name, and a
      // late answer must not replace the file of the picture on the screen.
      try Task.checkCancellation()
      let folder = folder.appending(path: request.language)
      let file = folder.appending(path: image.fileName)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try image.data.write(to: file, options: .atomic)
      let title = request.symbols.joined(separator: " vs ")
      let page = Self.page(of: request.symbols, language: request.language)
      return .ready(Ready(file: file, preview: preview, message: "\(title) · \(page.absoluteString)"))
    } catch let MarketComparisonError.notCovered(symbol) {
      return .refused(symbol: symbol)
    } catch MarketComparisonError.unauthorized {
      return .failed(.session)
    } catch {
      return .failed(.unavailable)
    }
  }
}
