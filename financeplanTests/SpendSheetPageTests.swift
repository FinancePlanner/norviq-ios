import XCTest

@testable import financeplan

@MainActor
final class SpendSheetPageTests: XCTestCase {
  nonisolated deinit {}

  func testASheetStartsOnItsForm() {
    XCTAssertFalse(SpendSheetPage(startsScanning: false).isScanning)
  }

  func testCancellingAScanGoesBackToTheForm() {
    var page = SpendSheetPage(startsScanning: false)
    page.showScanner()
    XCTAssertTrue(page.isScanning)

    XCTAssertTrue(page.cancelScan())
    XCTAssertFalse(page.isScanning)
  }

  func testCancellingASheetOpenedToScanClosesIt() {
    var page = SpendSheetPage(startsScanning: true)
    XCTAssertTrue(page.isScanning)

    XCTAssertFalse(page.cancelScan())
    XCTAssertTrue(page.isScanning, "The form would flash while the sheet closes")
  }

  /// After "Enter manually", or a receipt that filled the form in.
  func testCancellingALaterScanKeepsTheForm() {
    var page = SpendSheetPage(startsScanning: true)
    page.showForm()
    XCTAssertFalse(page.isScanning)
    page.showScanner()

    XCTAssertTrue(page.cancelScan())
    XCTAssertFalse(page.isScanning)
  }
}
