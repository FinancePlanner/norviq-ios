import AVFoundation
import SwiftUI
import VisionKit

/// The system's document camera. It finds the paper, straightens it, and lets
/// the user take several pages, which come back as JPEG data.
struct DocumentCameraView: UIViewControllerRepresentable {
  let onScan: ([Data]) -> Void
  let onCancel: () -> Void
  /// The camera cannot be used. The user can still choose a photo.
  let onFailure: () -> Void

  /// Asks for permission the first time. False when the user has refused it, and
  /// without a camera: the simulator has none, and still calls itself supported.
  static func isAllowed() async -> Bool {
    guard VNDocumentCameraViewController.isSupported, AVCaptureDevice.default(for: .video) != nil else { return false }
    return await AVCaptureDevice.requestAccess(for: .video)
  }

  func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
    let camera = VNDocumentCameraViewController()
    camera.delegate = context.coordinator
    return camera
  }

  func updateUIViewController(_: VNDocumentCameraViewController, context: Context) {
    context.coordinator.view = self
  }

  static func dismantleUIViewController(_: VNDocumentCameraViewController, coordinator: Coordinator) {
    coordinator.encoding?.cancel()
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
    nonisolated deinit {}

    var view: DocumentCameraView
    private(set) var encoding: Task<Void, Never>?

    init(_ view: DocumentCameraView) {
      self.view = view
    }

    func documentCameraViewController(_: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
      guard encoding == nil else { return }
      let pages = (0 ..< scan.pageCount).map(scan.imageOfPage)
      encoding = Task {
        let data = await Self.jpegs(pages)
        guard !Task.isCancelled else { return }
        view.onScan(data)
      }
    }

    func documentCameraViewControllerDidCancel(_: VNDocumentCameraViewController) {
      view.onCancel()
    }

    func documentCameraViewController(_: VNDocumentCameraViewController, didFailWithError _: any Error) {
      view.onFailure()
    }

    /// Encoding a full-size page is slow, so it stays off the main actor.
    @concurrent
    private nonisolated static func jpegs(_ pages: [UIImage]) async -> [Data] {
      pages.compactMap { $0.jpegData(compressionQuality: 0.9) }
    }
  }
}
