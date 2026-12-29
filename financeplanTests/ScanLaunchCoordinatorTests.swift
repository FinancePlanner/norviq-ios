import Factory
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

  // MARK: - Age

  /// A coordinator whose clock the test moves.
  private func coordinatorWithClock() -> (ScanLaunchCoordinator, advance: (Duration) -> Void) {
    var now = ContinuousClock.now
    return (ScanLaunchCoordinator(now: { now }), { now += $0 })
  }

  func testARequestOfFiveMinutesIsStillCarriedOut() {
    let (coordinator, advance) = coordinatorWithClock()
    coordinator.request()
    advance(.seconds(300))

    XCTAssertTrue(consume(coordinator))
  }

  func testAnOlderRequestIsDropped() {
    let (coordinator, advance) = coordinatorWithClock()
    coordinator.request()
    advance(.seconds(301))

    XCTAssertFalse(consume(coordinator))
    XCTAssertFalse(coordinator.isPending)
  }

  func testAnOlderRequestIsDroppedWhileLockedOrCovered() {
    for (isLocked, isCovered) in [(true, false), (false, true)] {
      let (coordinator, advance) = coordinatorWithClock()
      coordinator.request()
      advance(.seconds(301))

      XCTAssertFalse(consume(coordinator, isLocked: isLocked, isCovered: isCovered))
      XCTAssertFalse(coordinator.isPending)
    }
  }

  func testAskingAgainStartsTheFiveMinutesAgain() {
    let (coordinator, advance) = coordinatorWithClock()
    coordinator.request()
    let first = coordinator.requestedAt
    advance(.seconds(200))
    coordinator.request()
    XCTAssertNotEqual(coordinator.requestedAt, first, "The views would not notice the second request")
    advance(.seconds(200))

    XCTAssertTrue(consume(coordinator))
  }

  // MARK: - A scanner on screen

  func testARequestDuringAScanIsNotReplayedAfterIt() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.setScannerShown(true)
    coordinator.request()
    XCTAssertFalse(coordinator.isPending)
    coordinator.setScannerShown(false)

    XCTAssertFalse(consume(coordinator))
  }

  /// Asked for twice, the second time while the sheet was still opening.
  func testAScannerThatOpensAnswersTheWaitingRequest() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()
    coordinator.setScannerShown(true)
    coordinator.setScannerShown(false)

    XCTAssertFalse(consume(coordinator))
  }

  func testARequestAfterAScanIsCarriedOut() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.setScannerShown(true)
    coordinator.setScannerShown(false)
    coordinator.request()

    XCTAssertTrue(consume(coordinator))
  }

  // MARK: - What the home screen asks

  private typealias Screen = ScanLaunchCoordinator.Screen

  private func screen(
    isSignedIn: Bool? = true, isLocked: Bool = false, isHomeCovered: Bool = false, isAnythingPresented: Bool = false
  ) -> Screen {
    Screen(
      isSignedIn: isSignedIn, isLocked: isLocked, isHomeCovered: isHomeCovered, isAnythingPresented: isAnythingPresented)
  }

  /// Shows the coordinator one screen after another, and returns how many it
  /// looked at and how often it opened the scanner.
  private func run(
    _ coordinator: ScanLaunchCoordinator, _ screens: [Screen], beforeEach: () -> Void = {}
  ) async -> (looks: Int, opened: Int) {
    var looks = 0
    var opened = 0
    await coordinator.openWhenClear(checkEvery: .milliseconds(1)) {
      beforeEach()
      looks += 1
      // Past the end is a loop that should have stopped.
      if looks > screens.count { coordinator.dropIfSignedOut(false) }
      return screens[min(looks, screens.count) - 1]
    } open: {
      opened += 1
    }
    return (looks, opened)
  }

  func testAClearScreenOpensTheScannerAtOnce() async {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    let result = await run(coordinator, [screen(), screen()])

    XCTAssertEqual(result.looks, 1)
    XCTAssertEqual(result.opened, 1)
    XCTAssertFalse(coordinator.isPending)
  }

  func testNothingIsLookedAtWithoutARequest() async {
    let result = await run(ScanLaunchCoordinator(), [screen()])

    XCTAssertEqual(result.looks, 0)
    XCTAssertEqual(result.opened, 0)
  }

  func testTheScannerOpensOnceEverythingInTheWayIsGone() async {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    let result = await run(coordinator, [
      // The session is still being restored: neither signed in nor signed out.
      screen(isSignedIn: nil),
      screen(isLocked: true),
      screen(isHomeCovered: true),
      screen(isAnythingPresented: true),
      screen()
    ])

    XCTAssertEqual(result.looks, 5)
    XCTAssertEqual(result.opened, 1)
  }

  func testWaitingEndsWhenTheRequestIsTooOld() async {
    let (coordinator, advance) = coordinatorWithClock()
    coordinator.request()

    let covered = screen(isAnythingPresented: true)
    let result = await run(coordinator, [covered, covered, covered, screen()]) { advance(.seconds(101)) }

    XCTAssertEqual(result.looks, 3)
    XCTAssertEqual(result.opened, 0)
    XCTAssertFalse(coordinator.isPending)
  }

  /// The home screen stops asking when the app leaves the front. The request stays.
  func testACancelledWaitKeepsTheRequest() async {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    var looks = 0
    let waiting = Task {
      await coordinator.openWhenClear(checkEvery: .seconds(60)) {
        looks += 1
        return self.screen(isLocked: true)
      } open: {
        XCTFail("Opened while locked")
      }
    }
    for _ in 0..<100 where looks == 0 { await Task.yield() }
    waiting.cancel()
    await waiting.value

    XCTAssertEqual(looks, 1)
    XCTAssertTrue(coordinator.isPending)
  }

  // MARK: - A home screen that may give way to onboarding

  func testATemporaryHomeKeepsTheRequestForTheRealOne() async {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()
    coordinator.isHomeSettled = false

    var checks = 0
    let result = await run(coordinator, [screen(), screen(), screen()]) {
      checks += 1
      // The server has answered: this user has finished onboarding.
      if checks == 3 { coordinator.isHomeSettled = true }
    }

    XCTAssertEqual(result.looks, 3)
    XCTAssertEqual(result.opened, 1)
  }

  func testATemporaryHomeDropsTheRequestAfterFiveMinutes() async {
    let (coordinator, advance) = coordinatorWithClock()
    coordinator.request()
    coordinator.isHomeSettled = false

    let result = await run(coordinator, [screen(), screen(), screen(), screen()]) { advance(.seconds(101)) }

    XCTAssertEqual(result.looks, 3)
    XCTAssertEqual(result.opened, 0)
    XCTAssertFalse(coordinator.isPending)
  }

  /// Home, onboarding for a while, and Home again.
  func testTheRequestOutlivesOnboardingForFiveMinutes() async {
    for (minutes, opened) in [(4, 1), (6, 0)] {
      let (coordinator, advance) = coordinatorWithClock()
      coordinator.request()
      coordinator.isHomeSettled = false
      let temporaryHome = Task {
        await coordinator.openWhenClear(checkEvery: .seconds(60), screen: { self.screen() }, open: {
          XCTFail("Opened before onboarding")
        })
      }
      for _ in 0..<10 { await Task.yield() }
      temporaryHome.cancel()
      await temporaryHome.value
      XCTAssertTrue(coordinator.isPending)

      advance(.seconds(minutes * 60))
      coordinator.isHomeSettled = true
      let result = await run(coordinator, [screen()])

      XCTAssertEqual(result.opened, opened, "after \(minutes) minutes")
      XCTAssertFalse(coordinator.isPending)
    }
  }

  func testOnlyAUserWhoFinishedOnThisDeviceNeedsNoServer() {
    func isCertain(requiresQuestionnaire: Bool = false, hasImported: Bool = true, hasUserID: Bool = true) -> Bool {
      OnboardingFunnelRouting.isHomeCertain(
        localRequiresQuestionnaire: requiresQuestionnaire, localHasImported: hasImported, hasUserID: hasUserID)
    }

    XCTAssertTrue(isCertain())
    XCTAssertFalse(isCertain(requiresQuestionnaire: true))
    XCTAssertFalse(isCertain(hasImported: false))
    XCTAssertFalse(isCertain(hasUserID: false))
  }

  // MARK: - Signed out

  func testOnlyASignedOutAppDropsTheRequest() {
    let coordinator = ScanLaunchCoordinator()
    coordinator.request()

    coordinator.dropIfSignedOut(nil)
    XCTAssertTrue(coordinator.isPending, "A cold start from Siri lost its request")
    coordinator.dropIfSignedOut(true)
    XCTAssertTrue(coordinator.isPending)
    coordinator.dropIfSignedOut(false)
    XCTAssertFalse(coordinator.isPending)
  }

  // MARK: - The intent

  func testTheIntentAsksTheSharedCoordinator() async throws {
    Container.shared.scanLaunchCoordinator.reset()
    defer { Container.shared.scanLaunchCoordinator.reset() }

    _ = try await ScanExpenseIntent().perform()

    XCTAssertTrue(Container.shared.scanLaunchCoordinator().isPending)
  }
}
