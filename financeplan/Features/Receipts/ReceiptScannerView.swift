import Factory
import PhotosUI
import SwiftUI

/// Reads a receipt with the camera or from a photo. It takes the place of the
/// form in the form's own sheet, and has no sheet of its own except the paywall.
///
/// Anyone can open it: a receipt's QR code is read on the device, for free. Only
/// a receipt without one needs Pro.
struct ReceiptScannerView: View {
  let onScan: (ReceiptScan) -> Void
  /// Nil closes the sheet.
  var onCancel: (() -> Void)?
  /// Nil closes the sheet.
  var onEnterManually: (() -> Void)?

  @Environment(\.dismiss) private var dismiss
  @InjectedObservable(\.aiConsentStore) private var aiConsent
  @InjectedObservable(\Container.billingManager) private var billingManager
  @State private var model = ReceiptCaptureModel(
    reader: Container.shared.receiptsHTTPClient(),
    qr: ReceiptQRReader(),
    isPro: { Container.shared.billingManager().isPro },
    allowsAI: { Container.shared.aiConsentStore().allowsAI }
  )
  /// Nil until it is known whether the camera can be used.
  @State private var hasCamera: Bool?
  @State private var isCapturing = true
  @State private var photo: PhotosPickerItem?
  @State private var pages: [Data] = []
  /// A new number starts a new read, and ends the one still running.
  @State private var readID = 0
  @State private var asksForAIConsent = false
  @State private var isPaywallPresented = false

  var body: some View {
    VStack(spacing: 0) {
      FormSheetHeader(title: String(localized: "Scan receipt"), onDismiss: cancel)
      if isCapturing {
        capture
      } else {
        result
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(AppTheme.Colors.pageBackground.ignoresSafeArea())
    .onAppear { Container.shared.scanLaunchCoordinator().setScannerShown(true) }
    .onDisappear { Container.shared.scanLaunchCoordinator().setScannerShown(false) }
    .task { hasCamera = await DocumentCameraView.isAllowed() }
    .task { await aiConsent.refreshIfStale() }
    .task(id: readID) { await read() }
    .onChange(of: photo) { _, item in
      if item != nil { startReading() }
    }
    // Both read the same pages again, now that they can be uploaded; not when the
    // user is taking new ones.
    .onChange(of: aiConsent.allowsAI) { _, isAllowed in
      if isAllowed, !isCapturing, model.state == .needsConsent { startReading() }
    }
    .onChange(of: billingManager.isPro) { _, isPro in
      if isPro, !isCapturing, model.state == .needsPro { startReading() }
    }
    .aiConsentPrompt(isPresented: $asksForAIConsent)
    .sheet(isPresented: $isPaywallPresented) {
      PaywallView(billingManager: billingManager)
    }
  }

  // MARK: - Capture

  @ViewBuilder
  private var capture: some View {
    switch hasCamera {
    case nil:
      Color.clear
    case true?:
      DocumentCameraView(
        onScan: { scanned in
          pages = scanned
          startReading()
        },
        onCancel: cancel,
        onFailure: { hasCamera = false }
      )
      photoPicker
        .buttonStyle(.bordered)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    case false?:
      // A device without a camera has nothing to allow.
      ReceiptScanMessage(
        title: "Scan receipt", systemImage: "doc.text.viewfinder",
        message: CameraCaptureView.isAvailable ? "The camera can’t be used. Allow it in Settings, or choose photos." : nil
      ) {
        photoPicker
          .buttonStyle(.borderedProminent)
          .foregroundStyle(AppTheme.Colors.onTint)
        enterManuallyButton
      }
    }
  }

  private var photoPicker: some View {
    PhotosPicker(selection: $photo, matching: .images) {
      Label("Choose a photo", systemImage: "photo")
        .frame(maxWidth: .infinity, minHeight: 32)
    }
    .accessibilityIdentifier("receiptScanner.choosePhoto")
  }

  private var newPhotoButton: some View {
    Button { isCapturing = true } label: {
      Text("Try again").frame(maxWidth: .infinity, minHeight: 32)
    }
    .buttonStyle(.bordered)
    .accessibilityIdentifier("receiptScanner.tryAgain")
  }

  private var enterManuallyButton: some View {
    Button { (onEnterManually ?? { dismiss() })() } label: {
      Text("Enter manually").frame(maxWidth: .infinity, minHeight: 32)
    }
    .buttonStyle(.bordered)
    .accessibilityIdentifier("receiptScanner.enterManually")
  }

  // MARK: - Result

  @ViewBuilder
  private var result: some View {
    // A photo from iCloud can take a while before there is anything to read. Until
    // then `state` is about the photo before it.
    switch photo == nil ? model.state : .reading {
    case .idle, .reading:
      VStack(spacing: 12) {
        ProgressView().accessibilityHidden(true)
        Text("Reading receipt…").typography(.body)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityElement(children: .combine)
    case .needsPro:
      ReceiptScanMessage(
        title: "This receipt has no QR code", systemImage: "qrcode",
        message: "Reading photos is a Pro feature. QR codes are free."
      ) {
        actionButton("See Pro") { isPaywallPresented = true }
        newPhotoButton
        enterManuallyButton
      }
    case .needsConsent:
      // When the server refused, the app has shown its own sheet already.
      ReceiptScanMessage(
        title: "This receipt has no QR code", systemImage: "sparkles",
        message: "AI features are off. They need your permission to send data to Norviq's AI providers, Anthropic and OpenRouter."
      ) {
        actionButton("Review and allow") { asksForAIConsent = true }
        newPhotoButton
        enterManuallyButton
      }
    case let .failed(failure):
      ReceiptScanMessage(
        title: "Couldn’t read the receipt", systemImage: "exclamationmark.triangle", message: Self.message(for: failure)
      ) {
        actionButton("Try again") { tryAgain(after: failure) }
        enterManuallyButton
      }
    }
  }

  private func actionButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).frame(maxWidth: .infinity, minHeight: 32)
    }
    .buttonStyle(.borderedProminent)
    // White, the default, cannot be read on the gold of dark mode.
    .foregroundStyle(AppTheme.Colors.onTint)
  }

  private static func message(for failure: ReceiptScanFailure) -> LocalizedStringKey {
    switch failure {
    case .unreadable: "Couldn’t read that receipt photo. Try another or enter manually."
    case .unavailable: "Couldn’t scan that photo. Try again or enter manually."
    case .offline: "You’re offline. Check your connection and try again, or enter manually."
    }
  }

  // MARK: - Actions

  private func cancel() {
    (onCancel ?? { dismiss() })()
  }

  private func startReading() {
    isCapturing = false
    readID += 1
  }

  /// The same photo again is no use when nothing could be read in it.
  private func tryAgain(after failure: ReceiptScanFailure) {
    if failure == .unreadable {
      isCapturing = true
    } else {
      startReading()
    }
  }

  /// Runs in the view's task, so it ends with the screen.
  private func read() async {
    guard readID > 0 else { return }
    if let photo {
      let data = try? await photo.loadTransferable(type: Data.self)
      guard !Task.isCancelled else { return }
      pages = data.map { [$0] } ?? []
      self.photo = nil
    }
    guard let scan = await model.read(pages: pages), !Task.isCancelled else { return }
    onScan(scan)
  }
}

/// What happened, and what to do now. It scrolls, so that the buttons can be
/// reached at the largest text sizes.
private struct ReceiptScanMessage<Actions: View>: View {
  let title: LocalizedStringKey
  let systemImage: String
  var message: LocalizedStringKey?
  @ViewBuilder let actions: () -> Actions

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        Image(systemName: systemImage)
          .font(.largeTitle)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .accessibilityHidden(true)
        Text(title)
          .typography(.headline)
          .accessibilityAddTraits(.isHeader)
        if let message {
          Text(message)
            .typography(.body)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        VStack(spacing: 12) { actions() }
          .controlSize(.large)
          .padding(.top, 8)
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: 420)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 20)
      .padding(.vertical, 32)
    }
    .scrollBounceBehavior(.basedOnSize)
  }
}
