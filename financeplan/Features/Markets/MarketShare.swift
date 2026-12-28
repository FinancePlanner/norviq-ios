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
}

struct DefaultMarketShareService: MarketShareServicing {
  private let client: MarketShareHTTPClient

  init(environmentManager: AppEnvironmentManager, session: any HTTPClientSession = URLSession.shared) {
    self.client = MarketShareHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: session,
      authTokenProvider: { await Container.shared.authSessionStore().authToken }
    )
  }

  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile {
    try await client.image(card, language: language)
  }
}

extension Container {
  var marketShareService: Factory<any MarketShareServicing> {
    self { @MainActor in DefaultMarketShareService(environmentManager: self.appEnvironment()) }
  }
}

/// Downloads a card's image when it is asked for, then hands it to the share
/// sheet as a file. The sheet opens only once there is an image, so a failure
/// is said on the screen and not lost inside the sheet.
@MainActor
@Observable
final class MarketShareModel {
  struct Ready: Identifiable {
    let id = UUID()
    let file: URL
    let preview: UIImage
  }

  enum Failure: Error { case notAnImage }

  var ready: Ready?
  var failed = false
  private(set) var isLoading = false

  private let service: any MarketShareServicing
  private let folder: URL

  init(
    service: any MarketShareServicing = Container.shared.marketShareService(),
    folder: URL = FileManager.default.temporaryDirectory.appending(path: "market-share")
  ) {
    self.service = service
    self.folder = folder
  }

  func share(_ card: MarketShareCard, language: String) async {
    guard !isLoading else { return }
    isLoading = true
    failed = false
    defer { isLoading = false }
    do {
      let image = try await service.image(card, language: language)
      guard let preview = UIImage(data: image.data) else { throw Failure.notAnImage }
      let file = folder.appending(path: image.fileName)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try image.data.write(to: file, options: .atomic)
      ready = Ready(file: file, preview: preview)
    } catch {
      failed = true
    }
  }
}

/// The share button in a Markets card's header.
struct MarketShareButton: View {
  let card: MarketShareCard
  /// The card's name, for the share sheet and VoiceOver.
  let title: LocalizedStringResource

  @State private var model = MarketShareModel()
  @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.english.rawValue

  /// In the language chosen in the app, which can differ from the bundle's
  /// until the next launch.
  private var localizedTitle: String {
    var title = title
    title.locale = Locale(identifier: AppLanguage.from(appLanguage).localeIdentifier)
    return String(localized: title)
  }

  var body: some View {
    @Bindable var model = model
    Button {
      Task { await model.share(card, language: AppLanguage.from(appLanguage).rawValue) }
    } label: {
      Image(systemName: "square.and.arrow.up")
        .opacity(model.isLoading ? 0 : 1)
        .overlay { if model.isLoading { ProgressView() } }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .foregroundStyle(AppTheme.Colors.secondaryText)
    .disabled(model.isLoading)
    .accessibilityLabel(Text("Share image: \(Text(title))"))
    .accessibilityIdentifier("markets.share.\(card.rawValue)")
    .sheet(item: $model.ready) { ready in
      ShareSheet(items: [
        LPLinkMetadataActivityItemSource(
          title: "\(localizedTitle) · Norviq",
          item: ready.file,
          previewImage: ready.preview
        )
      ])
      .presentationDetents([.medium, .large])
    }
    .alert("Couldn't get the image", isPresented: $model.failed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Check your connection and try again in a minute.")
    }
  }
}
