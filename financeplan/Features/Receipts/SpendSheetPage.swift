/// What a spend sheet shows: the receipt scanner or its form, one at a time.
struct SpendSheetPage {
  private(set) var isScanning: Bool
  private var hasShownForm: Bool

  init(startsScanning: Bool) {
    isScanning = startsScanning
    hasShownForm = !startsScanning
  }

  mutating func showScanner() {
    isScanning = true
  }

  mutating func showForm() {
    isScanning = false
    hasShownForm = true
  }

  /// Goes back to the form. False when it was never shown: the sheet then closes.
  mutating func cancelScan() -> Bool {
    guard hasShownForm else { return false }
    isScanning = false
    return true
  }
}
