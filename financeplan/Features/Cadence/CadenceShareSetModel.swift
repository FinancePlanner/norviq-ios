import Factory
import Foundation
import StockPlanShared
import UIKit

/// An image as the server sent it.
nonisolated struct CadenceShareFile: Equatable, Sendable {
  let data: Data
  let fileName: String
}

protocol CadenceShareServicing: Sendable {
  func shareSet(symbols: [String], language: String) async throws -> CadenceShareSetDTO
  func image(symbol: String, shape: CadenceShareShape, language: String) async throws -> CadenceShareFile
  func overview(symbols: [String], shape: CadenceShareShape, language: String) async throws -> CadenceShareFile
}

struct DefaultCadenceShareService: CadenceShareServicing {
  private let client: CadenceHTTPClient

  init(
    environmentManager: AppEnvironmentManager,
    session: any HTTPClientSession = URLSession.shared,
    authSessionManager: any AuthSessionManaging
  ) {
    self.client = CadenceHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: session,
      // Renews a token that ran out while the texts were being edited.
      authTokenProvider: { try? await authSessionManager.validAccessToken() }
    )
  }

  func shareSet(symbols: [String], language: String) async throws -> CadenceShareSetDTO {
    try await client.shareSet(symbols: symbols, language: language)
  }

  func image(symbol: String, shape: CadenceShareShape, language: String) async throws -> CadenceShareFile {
    try await client.shareImage(symbol: symbol, shape: shape, language: language)
  }

  func overview(symbols: [String], shape: CadenceShareShape, language: String) async throws -> CadenceShareFile {
    try await client.shareOverview(symbols: symbols, shape: shape, language: language)
  }
}

/// The posts of a set of stocks: an optional overview image, then an image and
/// an editable text per stock.
@MainActor
@Observable
final class CadenceShareSetModel {
  enum Phase: Equatable {
    case loading, ready
    /// Cadence is off for this account.
    case off
    case failed(String)
  }

  /// One post of the set.
  enum Post: Hashable {
    case overview
    case stock(String)
  }

  struct Picture: Equatable {
    let file: URL
    let preview: UIImage
  }

  enum ImageState: Equatable {
    case loaded(Picture)
    case failed
  }

  /// What the screen's image task depends on: a change starts it again.
  struct ImageRequest: Equatable {
    let isReady: Bool
    let shape: CadenceShareShape
    let showsOverview: Bool
    let attempt: Int
  }

  private struct ImageKey: Hashable {
    let post: Post
    let shape: CadenceShareShape
  }

  let symbols: [String]
  let language: String
  private(set) var phase: Phase = .loading
  private(set) var items: [CadenceShareItemDTO] = []
  /// Stocks the server left out: no reading yet.
  private(set) var skipped: [String] = []
  /// The post of each stock, by symbol, as the user left it.
  var texts: [String: String] = [:]
  private(set) var shownKinds: Set<CadenceSharePrivateKind> = []
  var shape: CadenceShareShape = .wide
  var showsOverview = true

  private var images: [ImageKey: ImageState] = [:]
  private var attempt = 0
  private let service: any CadenceShareServicing
  private let folder: URL

  init(
    symbols: [String],
    language: String,
    service: any CadenceShareServicing = Container.shared.cadenceShareService(),
    folder: URL = FileManager.default.temporaryDirectory.appending(path: "cadence-share")
  ) {
    self.symbols = symbols
    self.language = language
    self.service = service
    self.folder = folder
  }

  // Not isolated: a synthesised isolated deinit can abort on iOS 18/26.
  nonisolated deinit {}

  var isThread: Bool { items.count > 1 }
  var offeredKinds: [CadenceSharePrivateKind] { CadenceShareText.offeredKinds(items) }
  var imageRequest: ImageRequest {
    ImageRequest(isReady: phase == .ready, shape: shape, showsOverview: showsOverview, attempt: attempt)
  }

  /// The posts on screen, in order.
  var posts: [Post] {
    (isThread && showsOverview ? [.overview] : []) + items.map { .stock($0.symbol) }
  }

  /// True once a text differs from what the switches alone would give.
  var hasEdits: Bool {
    items.enumerated().contains { index, item in
      let untouched = CadenceSharePrivateKind.allCases.filter(shownKinds.contains).reduce(
        CadenceShareText.first(item, position: index + 1, of: items.count)
      ) { CadenceShareText.setting($1, on: true, in: $0, item: item) }
      return texts[item.symbol] != untouched
    }
  }

  func load() async {
    // Coming back to the screen must not undo what was typed.
    guard phase != .ready else { return }
    phase = .loading
    do {
      let set = try await service.shareSet(symbols: symbols, language: language)
      guard !Task.isCancelled else { return }
      items = set.items
      skipped = set.skipped.map(\.symbol)
      texts = Dictionary(
        set.items.enumerated().map { index, item in
          (item.symbol, CadenceShareText.first(item, position: index + 1, of: set.items.count))
        },
        uniquingKeysWith: { first, _ in first }
      )
      phase = .ready
    } catch {
      if Task.isCancelled || CadenceStore.isCancellation(error) { return }
      phase = CadenceStore.isFeatureOff(error) ? .off : .failed(error.localizedDescription)
    }
  }

  /// Loads the images on screen that are missing, one after the other: the
  /// server draws only two at once for everybody.
  func loadImages() async {
    guard phase == .ready else { return }
    while !Task.isCancelled, let post = posts.first(where: { image($0) == nil }) {
      let key = ImageKey(post: post, shape: shape)
      do {
        let picture = try await picture(for: key)
        guard !Task.isCancelled else { return }
        images[key] = .loaded(picture)
      } catch {
        if Task.isCancelled || CadenceStore.isCancellation(error) { return }
        images[key] = .failed
      }
    }
  }

  /// The image of a post in the shape on screen; nil while it is on its way.
  func image(_ post: Post) -> ImageState? {
    images[ImageKey(post: post, shape: shape)]
  }

  func retryImage(_ post: Post) {
    images[ImageKey(post: post, shape: shape)] = nil
    attempt += 1
  }

  func setShown(_ kind: CadenceSharePrivateKind, _ isShown: Bool) {
    if isShown { shownKinds.insert(kind) } else { shownKinds.remove(kind) }
    for item in items {
      texts[item.symbol] = CadenceShareText.setting(kind, on: isShown, in: texts[item.symbol] ?? "", item: item)
    }
  }

  private enum ImageError: Error { case notAnImage }

  private func picture(for key: ImageKey) async throws -> Picture {
    let file = switch key.post {
    case .overview: try await service.overview(symbols: items.map(\.symbol), shape: key.shape, language: language)
    case let .stock(symbol): try await service.image(symbol: symbol, shape: key.shape, language: language)
    }
    // A set can hold 11 images in two shapes: keep small previews, and the
    // full size on disk.
    let width: CGFloat = 900
    let size = CGSize(width: width, height: width / key.shape.aspectRatio)
    guard let preview = await UIImage(data: file.data)?.byPreparingThumbnail(ofSize: size) else {
      throw ImageError.notAnImage
    }
    let shapeFolder = folder.appending(path: key.shape.rawValue)
    try FileManager.default.createDirectory(at: shapeFolder, withIntermediateDirectories: true)
    let url = shapeFolder.appending(path: file.fileName)
    try file.data.write(to: url, options: .atomic)
    return Picture(file: url, preview: preview)
  }
}
