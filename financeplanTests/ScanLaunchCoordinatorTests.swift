import XCTest

@testable import financeplan

@MainActor
final class ScanLaunchCoordinatorTests: XCTestCase {
  nonisolated deinit {}

  private func consume(
    _ coordinator: ScanLaunchCoordinator,
    isSignedIn: Bool = true,
    isLocked: Bool = false,
    isCovered: Bool = false
  ) -> Bool {
    coordinator.consume(isSignedIn: isSignedIn, isLocked: isLocked, isCovered: isCovered)
  }

  func testNothingToConsumeWithoutARequest() {
    let coordinator = ScanLaunchCoordinator()

    XCTAssertFalse(coordinator.isPending)
    XCTAssertFalse(consume(coordinator))
  }

  func testARequestIsConsumedExactlyOnce() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()
    XCTAssertTrue(coordinator.isPending)

    XCTAssertTrue(consume(coordinator))
    XCTAssertFalse(coordinator.isPending)
    XCTAssertFalse(consume(coordinator))
  }

  func testTwoRequestsBeforeTheScanAskForOneScan() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()
    coordinator.request()

    XCTAssertTrue(consume(coordinator))
    XCTAssertFalse(consume(coordinator))
  }

  func testTheRequestWaitsWhileTheAppIsLocked() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    XCTAssertFalse(consume(coordinator, isLocked: true))
    XCTAssertTrue(coordinator.isPending)
    XCTAssertTrue(consume(coordinator))
  }

  func testTheRequestWaitsWhileASheetCoversTheScreen() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    XCTAssertFalse(consume(coordinator, isCovered: true))
    XCTAssertTrue(coordinator.isPending)
    XCTAssertTrue(consume(coordinator))
  }

  func testSigningOutDropsTheRequest() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    XCTAssertFalse(consume(coordinator, isSignedIn: false))
    XCTAssertFalse(coordinator.isPending)
    XCTAssertFalse(consume(coordinator))
  }

  func testSignedOutDropsTheRequestEvenWhenLockedAndCovered() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    XCTAssertFalse(consume(coordinator, isSignedIn: false, isLocked: true, isCovered: true))
    XCTAssertFalse(coordinator.isPending)
  }
}
