import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class AutomationNavigationDestinationTests: XCTestCase {
  /// Drift alerts are free; the automation rules are Pro.
  func testDriftAlertOpensTheFreeAllocationScreen() {
    let drift = AutomationNavigationDestination(pushDestination: "allocation_drift", id: "P1")
    XCTAssertEqual(drift, .allocationDrift("P1"))
    XCTAssertEqual(drift?.requiresPro, false)

    let rules = AutomationNavigationDestination(pushDestination: "rebalancing", id: "P1")
    XCTAssertEqual(rules, .rebalancing("P1"))
    XCTAssertEqual(rules?.requiresPro, true)

    let screen = AutomationNavigationDestination(pushDestination: "watchlist_screen", id: nil)
    XCTAssertEqual(screen, .smartScreen(nil))
    XCTAssertEqual(screen?.requiresPro, true)

    XCTAssertNil(AutomationNavigationDestination(pushDestination: nil, id: "P1"))
  }

  func testTodayRebalanceItemOpensTheAlertsPortfolio() {
    XCTAssertEqual(
      AutomationNavigationDestination(todayRequest: .rebalancing(portfolioID: "P1")), .allocationDrift("P1"))
    XCTAssertNil(AutomationNavigationDestination(todayRequest: .goals))
  }

  func testLoaderFindsTheAlertsPortfolio() async {
    let model = AllocationDriftViewModel(portfolioID: "P2") { [Self.portfolio("P1"), Self.portfolio("P2")] }
    await model.load()
    guard case let .loaded(portfolio) = model.state else { return XCTFail("got \(model.state)") }
    XCTAssertEqual(portfolio.id, "P2")
  }

  func testLoaderWithoutAMatchOffersThePortfolios() async {
    for id in ["gone", nil] {
      let model = AllocationDriftViewModel(portfolioID: id) { [Self.portfolio("P1"), Self.portfolio("P2")] }
      await model.load()
      guard case .notFound = model.state else { return XCTFail("got \(model.state)") }
    }
  }

  func testLoaderFailureCanBeRetried() async {
    var fails = true
    let model = AllocationDriftViewModel(portfolioID: "P1") {
      if fails { throw URLError(.notConnectedToInternet) }
      return [Self.portfolio("P1")]
    }
    await model.load()
    guard case .failed = model.state else { return XCTFail("got \(model.state)") }
    fails = false
    await model.load()
    guard case .loaded = model.state else { return XCTFail("got \(model.state)") }
  }

  private static func portfolio(_ id: String) -> Portfolio {
    Portfolio(
      id: id, ownerUserId: "me", name: id, purpose: .personal, ownership: .individual, mode: .actual,
      baseCurrency: "EUR", isDefault: false, archivedAt: nil, currentUserRole: .owner,
      capabilities: PortfolioCapabilities(
        canView: true, canEdit: true, canManageMembers: true, canManageConnections: true, canArchive: true,
        canDelete: true),
      createdAt: "2026-01-01T00:00:00.000Z")
  }
}
