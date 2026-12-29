import Foundation
import StockPlanShared
import UIKit
import XCTest

@testable import financeplan

/// Finds the payloads it was given for a page.
private struct QRStub: ReceiptQRReading {
  var payloads: [Data: [String]] = [:]

  func payloads(in image: Data) async -> [String] { payloads[image] ?? [] }
}

/// Answers uploads and lookups from closures, and keeps what it was sent.
private actor ReaderStub: ReceiptReading {
  struct Upload {
    let data: Data
    let contentType: String
  }

  struct Lookup: Equatable {
    let taxId: String?
    let merchant: String?
  }

  private(set) var uploads: [Upload] = []
  private(set) var lookups: [Lookup] = []
  /// Gets the number of the upload, from 0.
  private let onOCR: @Sendable (Int) async throws -> ReceiptDraftResponse
  private let onSuggestion: @Sendable () async throws -> ReceiptSuggestion?

  init(
    ocr: @escaping @Sendable (Int) async throws -> ReceiptDraftResponse = { _ in .photo },
    suggestion: @escaping @Sendable () async throws -> ReceiptSuggestion? = { nil }
  ) {
    onOCR = ocr
    onSuggestion = suggestion
  }

  func ocr(imageData: Data, contentType: String, filename _: String) async throws -> ReceiptDraftResponse {
    uploads.append(Upload(data: imageData, contentType: contentType))
    return try await onOCR(uploads.count - 1)
  }

  func suggestion(taxId: String?, merchant: String?) async throws -> ReceiptSuggestion? {
    lookups.append(Lookup(taxId: taxId, merchant: merchant))
    return try await onSuggestion()
  }
}

/// Holds callers until it opens. Waiting ignores cancellation.
private actor Gate {
  private var isOpen = false
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private var arrivals: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    guard !isOpen else { return }
    await withCheckedContinuation { continuation in
      waiting.append(continuation)
      arrivals.forEach { $0.resume() }
      arrivals = []
    }
  }

  /// Returns once a caller is waiting.
  func waitForCaller() async {
    guard waiting.isEmpty else { return }
    await withCheckedContinuation { arrivals.append($0) }
  }

  func open() {
    isOpen = true
    waiting.forEach { $0.resume() }
    waiting = []
  }
}

private extension ReceiptDraftResponse {
  static let photo = ReceiptDraftResponse(
    recognized: true,
    draft: ReceiptDraft(merchant: "Shop", total: 15, currency: "EUR", confidence: 0.6, source: .ocr),
    suggestion: ReceiptSuggestion(pillar: .fun, basis: "model")
  )
}

@MainActor
final class ReceiptCaptureModelTests: XCTestCase {
  nonisolated deinit {}

  /// Nobody can hold the seller's number `500000001`: its check digit would have
  /// to be 0. `999999990` is the number receipts carry when there is no named buyer.
  private let fiscalQR = "A:500000001*B:999999990*C:PT*D:FS*F:20261228*N:2.80*O:15.00"
  private let past = ReceiptSuggestion(pillar: .fun, categoryId: "c1", categoryName: "Eating out", basis: "history")

  private func makeModel(
    _ reader: any ReceiptReading,
    qr: QRStub = QRStub(),
    isPro: Bool = true,
    allowsAI: Bool = true,
    suggestionTimeout: Duration = .seconds(2)
  ) -> ReceiptCaptureModel {
    ReceiptCaptureModel(
      reader: reader,
      qr: qr,
      isPro: { isPro },
      allowsAI: { allowsAI },
      suggestionTimeout: suggestionTimeout
    )
  }

  private func png(width: CGFloat = 40, height: CGFloat = 30) -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
      UIColor.white.setFill()
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
  }

  // MARK: - QR code

  func testQRReceiptNeverUploads() async {
    let past = past
    let reader = ReaderStub(suggestion: { past })
    let front = Data("front".utf8), back = Data("back".utf8)
    let model = makeModel(
      reader,
      qr: QRStub(payloads: [front: ["https://example.com"], back: [fiscalQR]]),
      isPro: false,
      allowsAI: false
    )

    let scan = await model.read(pages: [front, back])

    XCTAssertEqual(scan?.draft.source, .qr)
    XCTAssertEqual(scan?.draft.total, 15)
    XCTAssertEqual(scan?.suggestion, past)
    XCTAssertEqual(model.state, .idle)
    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 0)
    let lookups = await reader.lookups
    XCTAssertEqual(lookups, [ReaderStub.Lookup(taxId: "500000001", merchant: nil)])
  }

  func testUnknownQRFallsThroughToPhoto() async {
    let reader = ReaderStub()
    let page = png()
    let model = makeModel(reader, qr: QRStub(payloads: [page: ["https://example.com"]]))

    let scan = await model.read(pages: [page])

    XCTAssertEqual(scan?.draft.source, .ocr)
    XCTAssertEqual(scan?.suggestion, ReceiptSuggestion(pillar: .fun, basis: "model"))
    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 1)
    let lookups = await reader.lookups
    XCTAssertEqual(lookups, [], "/ocr already looked at past spending")
  }

  // MARK: - Pro and consent

  func testFreeUserWithoutQR() async {
    let reader = ReaderStub()
    let model = makeModel(reader, isPro: false, allowsAI: false)

    let scan = await model.read(pages: [png()])

    XCTAssertNil(scan)
    XCTAssertEqual(model.state, .needsPro)
    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 0)
  }

  func testProUserWithoutConsent() async {
    let reader = ReaderStub()
    let model = makeModel(reader, allowsAI: false)

    let scan = await model.read(pages: [png()])

    XCTAssertNil(scan)
    XCTAssertEqual(model.state, .needsConsent)
    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 0)
  }

  // MARK: - Photo

  func testPhotoIsPreparedBeforeUpload() async throws {
    let reader = ReaderStub()
    let model = makeModel(reader)

    _ = await model.read(pages: [png(width: 4000, height: 3000), png()])

    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 1)
    let upload = try XCTUnwrap(uploads.first)
    XCTAssertEqual(upload.contentType, "image/jpeg")
    XCTAssertEqual(Array(upload.data.prefix(3)), [0xFF, 0xD8, 0xFF], "not a JPEG")
    let image = try XCTUnwrap(UIImage(data: upload.data))
    XCTAssertEqual(image.size.width * image.scale, 1568, accuracy: 1)
    XCTAssertEqual(image.size.height * image.scale, 1176, accuracy: 1)
  }

  func testUnreadablePagesAreNotUploaded() async {
    let reader = ReaderStub()
    let model = makeModel(reader)

    for pages in [[], [Data("not an image".utf8)]] {
      let scan = await model.read(pages: pages)
      XCTAssertNil(scan)
      XCTAssertEqual(model.state, .failed(.unreadable))
    }
    let uploads = await reader.uploads
    XCTAssertEqual(uploads.count, 0)
  }

  // MARK: - Suggestion lookup

  func testSlowSuggestionDoesNotBlock() async {
    let gate = Gate()
    let past = past
    let reader = ReaderStub(suggestion: {
      await gate.wait()
      return past
    })
    let page = Data("page".utf8)
    let model = makeModel(
      reader, qr: QRStub(payloads: [page: [fiscalQR]]), suggestionTimeout: .milliseconds(50)
    )

    // The gate opens only after the read has returned, so waiting for the
    // lookup, cancelled or not, would hang here.
    let scan = await model.read(pages: [page])
    await gate.open()

    XCTAssertEqual(scan?.draft.total, 15)
    XCTAssertNil(scan?.suggestion)
    XCTAssertEqual(model.state, .idle)
  }

  func testMissingSuggestionRoute() async {
    let reader = ReaderStub(suggestion: { throw ReceiptsHTTPClient.Error.invalidStatus(404) })
    let page = Data("page".utf8)
    let model = makeModel(reader, qr: QRStub(payloads: [page: [fiscalQR]]))

    let scan = await model.read(pages: [page])

    XCTAssertEqual(scan?.draft.total, 15)
    XCTAssertNil(scan?.suggestion)
    XCTAssertEqual(model.state, .idle)
  }

  func testNoLookupWithoutAMerchant() async {
    let reader = ReaderStub()
    let page = Data("page".utf8)
    let model = makeModel(reader, qr: QRStub(payloads: [page: ["A: *O:15.00"]]))

    let scan = await model.read(pages: [page])

    XCTAssertEqual(scan?.draft.total, 15)
    let lookups = await reader.lookups
    XCTAssertEqual(lookups, [])
  }

  // MARK: - Failures

  func testReadAgainAfterFailure() async {
    let reader = ReaderStub(ocr: { index in
      if index == 0 { throw URLError(.timedOut) }
      return .photo
    })
    let model = makeModel(reader)

    let first = await model.read(pages: [png()])
    XCTAssertNil(first)
    XCTAssertEqual(model.state, .failed(.unavailable))

    let second = await model.read(pages: [png()])
    XCTAssertEqual(second?.draft.total, 15)
    XCTAssertEqual(model.state, .idle)
  }

  func testErrors() async {
    let cases: [(any Error, ReceiptCaptureState)] = [
      (ReceiptsHTTPClient.Error.invalidStatus(503), .failed(.unavailable)),
      (URLError(.notConnectedToInternet), .failed(.offline)),
      (ReceiptsHTTPClient.Error.invalidStatus(402), .needsPro),
      (ReceiptsHTTPClient.Error.upgradeRequired("Upgrade"), .needsPro),
      (ReceiptsHTTPClient.Error.rejected(status: 403, message: "AI_CONSENT_REQUIRED"), .needsConsent),
      (ReceiptsHTTPClient.Error.unauthorized(nil), .failed(.unavailable))
    ]
    for (error, state) in cases {
      let model = makeModel(ReaderStub(ocr: { _ in throw error }))
      let scan = await model.read(pages: [png()])
      XCTAssertNil(scan)
      XCTAssertEqual(model.state, state, "\(error)")
    }

    let model = makeModel(ReaderStub(ocr: { _ in ReceiptDraftResponse(recognized: false, draft: nil) }))
    let scan = await model.read(pages: [png()])
    XCTAssertNil(scan)
    XCTAssertEqual(model.state, .failed(.unreadable))
  }

  func testCancelledReadIsNotAFailure() async {
    let gate = Gate()
    let reader = ReaderStub(ocr: { _ in
      await gate.wait()
      throw URLError(.cancelled)
    })
    let model = makeModel(reader)
    let page = png()

    let reading = Task { await model.read(pages: [page]) }
    await gate.waitForCaller()
    XCTAssertEqual(model.state, .reading)
    reading.cancel()
    await gate.open()

    let scan = await reading.value
    XCTAssertNil(scan)
    XCTAssertEqual(model.state, .idle)
  }

  func testNewerReadReplacesTheOlderOne() async {
    let gate = Gate()
    let reader = ReaderStub(ocr: { index in
      if index == 0 {
        await gate.wait()
        throw URLError(.timedOut)
      }
      return .photo
    })
    let model = makeModel(reader)
    let page = png()

    let older = Task { await model.read(pages: [page]) }
    await gate.waitForCaller()
    let newer = await model.read(pages: [page])
    await gate.open()

    let stale = await older.value
    XCTAssertNil(stale)
    XCTAssertEqual(newer?.draft.total, 15)
    XCTAssertEqual(model.state, .idle)
  }

  // MARK: - HTTP client

  /// The backend sends a message with every refusal, which must not hide the status.
  func testBackendRefusalsThroughTheClient() async throws {
    let cases: [(Int, String, ReceiptCaptureState)] = [
      (503, #"{"error":true,"reason":"Receipt OCR is not available."}"#, .failed(.unavailable)),
      (403, #"{"success":false,"code":"upgrade_required","error":"Upgrade to Pro."}"#, .needsPro),
      (403, #"{"error":true,"reason":"AI_CONSENT_REQUIRED"}"#, .needsConsent),
      (402, #"{"error":true,"reason":"Upgrade to Pro."}"#, .needsPro)
    ]
    for (status, body, state) in cases {
      let session = TerminalSessionMock()
      session.handler = { terminalHTTPResponse($0, status: status, json: body) }
      let model = makeModel(try makeClient(session))
      let scan = await model.read(pages: [png()])
      XCTAssertNil(scan)
      XCTAssertEqual(model.state, state, "\(status)")
      XCTAssertEqual(session.requests.first?.url?.path, "/v1/receipts/ocr")
    }
  }

  func testLookupSendsOnlyTheMerchant() async throws {
    let session = TerminalSessionMock()
    session.handler = {
      terminalHTTPResponse($0, status: 200, json: #"{"suggestion":{"pillar":"fun","basis":"history"}}"#)
    }
    let page = Data("page".utf8)
    let model = makeModel(try makeClient(session), qr: QRStub(payloads: [page: [fiscalQR]]), isPro: false)

    let scan = await model.read(pages: [page])

    XCTAssertEqual(scan?.suggestion, ReceiptSuggestion(pillar: .fun, basis: "history"))
    XCTAssertEqual(session.requests.count, 1)
    let request = try XCTUnwrap(session.requests.first)
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url?.path, "/v1/receipts/suggestion")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    XCTAssertEqual(terminalJSONBody(request) as? [String: String], ["taxId": "500000001"])
  }

  /// The client renews an expiring login before it sends the lookup.
  func testSlowLoginRenewalDoesNotBlock() async throws {
    let gate = Gate()
    let session = TerminalSessionMock()
    session.handler = { terminalHTTPResponse($0, status: 200, json: "{}") }
    let client = try makeClient(session) {
      await gate.wait()
      return "token"
    }
    let page = Data("page".utf8)
    let model = makeModel(
      client, qr: QRStub(payloads: [page: [fiscalQR]]), suggestionTimeout: .milliseconds(50)
    )

    // As in testSlowSuggestionDoesNotBlock, waiting for the renewal would hang.
    let scan = await model.read(pages: [page])
    let sent = session.requests.count
    await gate.open()

    XCTAssertEqual(scan?.draft.total, 15)
    XCTAssertNil(scan?.suggestion)
    XCTAssertEqual(model.state, .idle)
    XCTAssertEqual(sent, 0)
  }

  private func makeClient(
    _ session: TerminalSessionMock,
    token: @escaping @Sendable () async -> String? = { "token" }
  ) throws -> ReceiptsHTTPClient {
    ReceiptsHTTPClient(
      baseURL: try XCTUnwrap(URL(string: "https://api.example.com")),
      session: session,
      authTokenProvider: token
    )
  }
}
