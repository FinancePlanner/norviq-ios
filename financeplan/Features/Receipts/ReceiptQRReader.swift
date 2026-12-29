import Foundation
import Vision

/// Finds the QR codes in a picture of a receipt, on the device.
nonisolated protocol ReceiptQRReading: Sendable {
  func payloads(in image: Data) async -> [String]
}

nonisolated struct ReceiptQRReader: ReceiptQRReading {
  /// The text of every QR code found. A picture Vision cannot read has none, so
  /// the receipt is then read as a photo. `@concurrent` keeps the blocking
  /// detection off the main actor.
  @concurrent
  func payloads(in image: Data) async -> [String] {
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try? VNImageRequestHandler(data: image).perform([request])
    return (request.results ?? []).compactMap(\.payloadStringValue)
  }
}
