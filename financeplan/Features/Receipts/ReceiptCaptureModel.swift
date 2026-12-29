import Foundation
import Observation
import StockPlanShared

/// A receipt that was read, and where the expense probably belongs.
nonisolated struct ReceiptScan: Equatable {
  let draft: ReceiptDraft
  let suggestion: ReceiptSuggestion?
}

nonisolated enum ReceiptCaptureState: Equatable {
  case idle, reading, needsPro, needsConsent, failed(ReceiptScanFailure)
}

nonisolated enum ReceiptScanFailure: Equatable {
  /// Nothing usable was found in the photo.
  case unreadable
  /// The server cannot read receipts now.
  case unavailable
  case offline
}

/// The server's part of a scan.
nonisolated protocol ReceiptReading: Sendable {
  func ocr(imageData: Data, contentType: String, filename: String) async throws -> ReceiptDraftResponse
  func suggestion(taxId: String?, merchant: String?) async throws -> ReceiptSuggestion?
}

/// Reads one receipt from its pages. A fiscal QR code is read on the device, for
/// free. Without one, the first page is uploaded for AI to read, which needs Pro
/// and AI consent.
@MainActor
@Observable
final class ReceiptCaptureModel {
  nonisolated deinit {}

  private(set) var state: ReceiptCaptureState = .idle

  private let reader: any ReceiptReading
  private let qr: any ReceiptQRReading
  private let isPro: () -> Bool
  private let allowsAI: () -> Bool
  private let suggestionTimeout: Duration
  @ObservationIgnored private var latestRead = 0

  init(
    reader: any ReceiptReading,
    qr: any ReceiptQRReading,
    isPro: @escaping () -> Bool,
    allowsAI: @escaping () -> Bool,
    suggestionTimeout: Duration = .seconds(2)
  ) {
    self.reader = reader
    self.qr = qr
    self.isPro = isPro
    self.allowsAI = allowsAI
    self.suggestionTimeout = suggestionTimeout
  }

  /// Returns nil when there is no receipt to show; `state` then says why. A
  /// cancelled read goes back to `.idle`. A new read replaces one still running,
  /// which then returns nil and leaves `state` alone.
  func read(pages: [Data]) async -> ReceiptScan? {
    latestRead += 1
    let read = latestRead
    state = .reading

    var scan: ReceiptScan?
    var end = ReceiptCaptureState.idle
    do {
      scan = try await self.scan(pages, read: read)
    } catch {
      end = Self.state(after: error)
    }

    guard read == latestRead else { return nil }
    guard !Task.isCancelled else {
      state = .idle
      return nil
    }
    state = end
    return scan
  }

  private func scan(_ pages: [Data], read: Int) async throws -> ReceiptScan {
    let parser = FiscalReceiptQRParser()
    for page in pages {
      for payload in await qr.payloads(in: page) {
        guard let draft = parser.parse(payload) else { continue }
        return ReceiptScan(draft: draft, suggestion: await suggestion(for: draft))
      }
    }

    guard let photo = pages.first else { throw Stop(state: .failed(.unreadable)) }
    guard isPro() else { throw Stop(state: .needsPro) }
    guard allowsAI() else { throw Stop(state: .needsConsent) }
    guard let image = await Self.prepared(photo) else { throw Stop(state: .failed(.unreadable)) }
    // An upload costs an AI call, so a read nobody waits for stops here.
    guard read == latestRead, !Task.isCancelled else { throw CancellationError() }

    let response = try await reader.ocr(
      imageData: image.data, contentType: image.contentType, filename: "receipt.jpg"
    )
    guard response.recognized, let draft = response.draft else { throw Stop(state: .failed(.unreadable)) }
    return ReceiptScan(draft: draft, suggestion: response.suggestion)
  }

  /// Asks where past receipts of this merchant went. Slow, failed and missing
  /// answers are all nil. Neither task is awaited, so a lookup that ignores
  /// cancellation cannot hold the scan past the timeout.
  private func suggestion(for draft: ReceiptDraft) async -> ReceiptSuggestion? {
    let taxId = Self.nonBlank(draft.taxId)
    let merchant = Self.nonBlank(draft.merchant)
    guard taxId != nil || merchant != nil else { return nil }

    let (answers, first) = AsyncStream.makeStream(of: ReceiptSuggestion?.self)
    let lookup = Task.detached { [reader] in
      first.yield(try? await reader.suggestion(taxId: taxId, merchant: merchant))
    }
    let timer = Task.detached { [suggestionTimeout] in
      try? await Task.sleep(for: suggestionTimeout)
      first.yield(nil)
    }
    defer {
      lookup.cancel()
      timer.cancel()
    }
    // Also ends, without an answer, when the read is cancelled.
    for await answer in answers { return answer }
    return nil
  }

  /// Decoding and re-encoding a photo is slow, so it stays off the main actor.
  @concurrent
  private nonisolated static func prepared(_ photo: Data) async -> ScreenshotUploadImage? {
    UploadImagePreparer.prepare(photo)
  }

  private static func nonBlank(_ text: String?) -> String? {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return text
  }

  /// Ends a read in `state`.
  private struct Stop: Error {
    let state: ReceiptCaptureState
  }

  private static func state(after error: any Error) -> ReceiptCaptureState {
    if let stop = error as? Stop { return stop.state }
    if error is CancellationError { return .idle }
    if let code = (error as? URLError)?.code {
      switch code {
      case .cancelled: return .idle
      case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
        return .failed(.offline)
      default: return .failed(.unavailable)
      }
    }
    // The server has the last word on both: the app may not know them yet.
    if AIConsentRequired.matches(error) { return .needsConsent }
    if case .upgradeRequired? = error as? ReceiptsHTTPClient.Error { return .needsPro }
    if (error as? any HTTPClientError)?.statusCode == 402 { return .needsPro }
    return .failed(.unavailable)
  }
}
