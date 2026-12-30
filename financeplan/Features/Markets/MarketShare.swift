import Factory
import Foundation
import SwiftUI
import UIKit

/// The Markets cards the backend draws as an image. Raw values are its names.
nonisolated enum MarketShareCard: String, CaseIterable, Sendable {
  case mood, heatmap, movers
}

/// The image as the backend sent it.
nonisolated struct MarketShareFile: Equatable, Sendable {
  let data: Data
  let fileName: String
}

protocol MarketShareServicing: Sendable {
  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile
  func comparison(_ symbols: [String], language: String) async throws -> MarketShareFile
}

struct DefaultMarketShareService: MarketShareServicing {
  private let client: MarketShareHTTPClient

  init(
    environmentManager: AppEnvironmentManager,
    session: any HTTPClientSession = URLSession.shared,
    authSessionManager: any AuthSessionManaging
  ) {
    self.client = MarketShareHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: session,
      // Renews a token that ran out while Markets stayed open.
      authTokenProvider: { try? await authSessionManager.validAccessToken() }
    )
  }

  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile {
    try await client.image(card, language: language)
  }

  func comparison(_ symbols: [String], language: String) async throws -> MarketShareFile {
    try await client.comparison(symbols, language: language)
  }
}

extension Container {
  var marketShareService: Factory<any MarketShareServicing> {
    self { @MainActor in
      DefaultMarketShareService(
        environmentManager: self.appEnvironment(),
        authSessionManager: self.authSessionManager()
      )
    }
  }
}

/// Downloads a card's image when it is asked for, then hands it to the share
/// sheet as a file. The sheet opens only once there is an image, so a failure
/// is said on the screen and not lost inside the sheet.
///
/// The Markets screen owns one for all its cards: a card's header can change
/// layout, or the card go away, while its image loads.
@MainActor
@Observable
final class MarketShareModel {
  struct Ready: Identifiable {
    let id = UUID()
    let title: String
    let file: URL
    let preview: UIImage
  }

  enum Failure: Error { case notAnImage, session, unavailable }

  var ready: Ready?
  var failure: Failure?
  /// The card whose image is on its way. One at a time: there is one sheet.
  private(set) var loading: MarketShareCard?

  private let service: any MarketShareServicing
  private let folder: URL
  @ObservationIgnored private var task: Task<Void, Never>?

  init(
    service: any MarketShareServicing = Container.shared.marketShareService(),
    folder: URL = FileManager.default.temporaryDirectory.appending(path: "market-share")
  ) {
    self.service = service
    self.folder = folder
  }

  // Not isolated: a synthesised isolated deinit can abort on iOS 18/26.
  nonisolated deinit {}

  /// The share it started, or nil while another one is loading.
  @discardableResult
  func start(_ card: MarketShareCard, title: String, language: String) -> Task<Void, Never>? {
    guard loading == nil else { return nil }
    // Set here, not in the task: two taps in one turn must not start two.
    loading = card
    failure = nil
    let task = Task { await share(card, title: title, language: language) }
    self.task = task
    return task
  }

  /// Drops an image on its way, so that nothing opens over another screen.
  func cancel() {
    task?.cancel()
    task = nil
    loading = nil
  }

  private func share(_ card: MarketShareCard, title: String, language: String) async {
    guard !Task.isCancelled else { return }
    do {
      let image = try await service.image(card, language: language)
      // After a cancel, `loading` may already be the next share's.
      guard !Task.isCancelled else { return }
      guard let preview = UIImage(data: image.data) else { throw Failure.notAnImage }
      let file = folder.appending(path: image.fileName)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try image.data.write(to: file, options: .atomic)
      ready = Ready(title: title, file: file, preview: preview)
    } catch {
      guard !Task.isCancelled else { return }
      if case MarketMoodHTTPClient.Error.unauthorized = error {
        failure = .session
      } else {
        failure = error as? Failure ?? .unavailable
      }
    }
    loading = nil
  }
}

/// The share button in a Markets card's header. It needs the screen's
/// `marketShare(_:)`; without it there is no button.
struct MarketShareButton: View {
  let card: MarketShareCard
  /// The card's name, for the share sheet and VoiceOver.
  let title: LocalizedStringResource

  @Environment(MarketShareModel.self) private var model: MarketShareModel?
  @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.english.rawValue

  /// In the language chosen in the app, which can differ from the bundle's
  /// until the next launch.
  private var localizedTitle: String {
    var title = title
    title.locale = Locale(identifier: AppLanguage.from(appLanguage).localeIdentifier)
    return String(localized: title)
  }

  var body: some View {
    if let model {
      let isLoading = model.loading == card
      Button {
        model.start(card, title: "\(localizedTitle) · Norviq", language: AppLanguage.from(appLanguage).rawValue)
      } label: {
        Image(systemName: "square.and.arrow.up")
          .opacity(isLoading ? 0 : 1)
          .overlay { if isLoading { ProgressView() } }
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .disabled(model.loading != nil)
      .accessibilityLabel(Text("Share image: \(Text(title))"))
      .accessibilityValue(isLoading ? Text("Loading") : Text(verbatim: ""))
      .accessibilityIdentifier("markets.share.\(card.rawValue)")
    }
  }
}

extension View {
  /// Gives the cards inside their share buttons, and shows the sheet or the
  /// failure. Leaving the screen drops a share that is still loading.
  func marketShare(_ model: MarketShareModel) -> some View {
    modifier(MarketSharePresenter(model: model))
  }
}

private struct MarketSharePresenter: ViewModifier {
  @Bindable var model: MarketShareModel

  func body(content: Content) -> some View {
    content
      .environment(model)
      .onDisappear { model.cancel() }
      .sheet(item: $model.ready) { ready in
        ShareSheet(items: [
          LPLinkMetadataActivityItemSource(title: ready.title, item: ready.file, previewImage: ready.preview)
        ])
        .presentationDetents([.medium, .large])
      }
      .alert(
        "Couldn't get the image",
        isPresented: Binding { model.failure != nil } set: { if !$0 { model.failure = nil } },
        presenting: model.failure
      ) { _ in
        Button("OK", role: .cancel) {}
      } message: { failure in
        if case .session = failure {
          Text("Your session expired.")
        } else {
          Text("Check your connection and try again in a minute.")
        }
      }
  }
}
