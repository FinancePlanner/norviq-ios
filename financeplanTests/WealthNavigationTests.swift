import Foundation
import SwiftUI
import XCTest

@testable import financeplan

/// Wealth's segments: which ones show, and where a request lands.
@MainActor
final class WealthNavigationTests: XCTestCase {
  private let notFound = CadenceHTTPClient.Error.rejected(status: 404, message: "Not Found")

  private func makeDefaults() throws -> UserDefaults {
    let name = "WealthNavigationTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
    return defaults
  }

  // MARK: - Segments

  func testCadenceShowsOnlyWhileItIsOn() async {
    XCTAssertEqual(WealthSegment.visible(showsCadence: true), [.portfolio, .cadence, .markets])
    XCTAssertEqual(WealthSegment.visible(showsCadence: false), [.portfolio, .markets])
  }

  func testASegmentThatIsOffFallsBackToPortfolio() async {
    XCTAssertEqual(WealthSegment.cadence.resolved(showsCadence: false), .portfolio)
    XCTAssertEqual(WealthSegment.cadence.resolved(showsCadence: true), .cadence)
    XCTAssertEqual(WealthSegment.markets.resolved(showsCadence: false), .markets)
  }

  /// Its row is on the Cadence segment; the portfolio's menu has it only
  /// while that segment is off.
  func testTheDipFinderHasOneWayIn() async throws {
    for showsCadence in [true, false] {
      let onCadence = WealthSegment.visible(showsCadence: showsCadence).contains(.cadence)
      XCTAssertNotEqual(onCadence, WealthSegment.menuHoldsDipFinder(showsCadence: showsCadence))
    }
    let features = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("financeplan/Features")
    let cadence = try String(
      contentsOf: features.appendingPathComponent("Cadence/CadenceZonesScreen.swift"), encoding: .utf8)
    XCTAssertTrue(cadence.contains("DipFinderEntryRow()"))
    let wealth = try String(contentsOf: features.appendingPathComponent("Portfolio/WealthRoot.swift"), encoding: .utf8)
    XCTAssertTrue(wealth.contains("if WealthSegment.menuHoldsDipFinder(showsCadence: cadenceStore.showsSegment)"))
  }

  func testShowingASegmentClosesWhatIsOpenAboveIt() async {
    let navigation = WealthNavigation()
    navigation.path.append(AppDestination.compareCompanies)

    navigation.show(.cadence)

    XCTAssertEqual(navigation.segment, .cadence)
    XCTAssertTrue(navigation.path.isEmpty)
  }

  func testOpeningAPageReplacesWhatIsOpen() async {
    let navigation = WealthNavigation()
    navigation.path.append(AppDestination.compareCompanies)
    navigation.path.append(AppDestination.compareCompanies)

    navigation.open(PortfolioStockRoute(stockID: "1", symbol: "AMZN"))

    var expected = NavigationPath()
    expected.append(PortfolioStockRoute(stockID: "1", symbol: "AMZN"))
    XCTAssertEqual(navigation.path, expected)
  }

  /// The tab keeps the segment it was left on, so a request that named none
  /// would land wherever the user last was.
  func testEveryRequestForWealthNamesItsSegment() async {
    let requests: [NavigationRequest] = [
      .stock(symbol: "AAPL"), .portfolio(automation: nil), .tax, .budget, .thesisWatch,
      .social(inviteCode: nil, section: nil), .boardPost, .groups, .marketBrief, .marketMood, .cadence, .crypto,
      .reports,
      .insights, .settings, .goals, .rebalancing(portfolioID: nil)
    ]
    for request in requests {
      let target = NavigationResolver.target(for: request, groupsEnabled: true, socialEnabled: true)
      XCTAssertEqual(target?.segment != nil, target?.tab == .wealth, "\(request)")
    }
  }

  // MARK: - The remembered answer

  func testTheLastAnswerStandsUntilTheProbeAnswers() async throws {
    let defaults = try makeDefaults()
    let service = MockCadenceService()
    let first = CadenceStore(service: service, defaults: defaults)
    XCTAssertFalse(first.showsSegment, "Nothing is known on a first launch")
    await first.load()
    XCTAssertTrue(first.showsSegment)

    let second = CadenceStore(service: service, defaults: defaults)
    XCTAssertTrue(second.showsSegment, "The segment would pop in at every launch")
    XCTAssertFalse(second.isAvailable, "Remembered is not the same as confirmed")

    service.statusResult = .failure(URLError(.notConnectedToInternet))
    await second.load()
    XCTAssertTrue(second.showsSegment, "A failed probe is not an answer")

    service.statusResult = .failure(notFound)
    await second.load()
    XCTAssertFalse(second.showsSegment)
    XCTAssertFalse(CadenceStore(service: service, defaults: defaults).showsSegment, "Off is remembered too")
  }

  func testSigningOutForgetsTheAnswer() async throws {
    let defaults = try makeDefaults()
    let store = CadenceStore(service: MockCadenceService(), defaults: defaults)
    await store.load()

    store.reset()

    XCTAssertFalse(store.showsSegment)
    XCTAssertFalse(CadenceStore(service: MockCadenceService(), defaults: defaults).showsSegment)
  }
}
