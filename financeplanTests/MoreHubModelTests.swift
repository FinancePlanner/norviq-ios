import XCTest

@testable import financeplan

/// The rows of the More and Plan hubs: names from the destination table,
/// gates, Pro marks, and what a tap does.
final class MoreHubModelTests: XCTestCase {

  private let english = Locale(identifier: "en")

  private func config(enabled: Bool, groups: Bool) -> SocialConfig {
    var config = SocialConfig(
      enabled: enabled, contactsDiscovery: false, xImport: false, leaderboards: false, messaging: false
    )
    config.groups = groups
    return config
  }

  private func text(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = english
    return String(localized: resource)
  }

  private func titles(_ section: HubSection) -> [String] {
    section.rows.map { text($0.title) }
  }

  private func more(enabled: Bool = true, groups: Bool = true, badge: Int = 0, friends: Int = 0) -> [HubSection] {
    MoreHubModel.sections(
      social: config(enabled: enabled, groups: groups), groupsBadge: badge, friendsBadge: friends, locale: english)
  }

  private func row(_ id: String, in sections: [HubSection]) -> HubRow? {
    sections.flatMap(\.rows).first { $0.id == id }
  }

  // MARK: - More

  func testMoreWithEveryFlagOn() {
    let sections = more()
    XCTAssertEqual(sections.map { text($0.title) }, ["Intelligence", "Community", "Account"])
    XCTAssertEqual(
      titles(sections[0]), ["Insights", "Reports", "Chart builder"])
    XCTAssertEqual(titles(sections[1]), ["Groups", "Friends", "Boards"])
    XCTAssertEqual(titles(sections[2]), ["Brokers and imports", "Settings"])
  }

  /// Chart builder stays unmarked: the table says Pro, but its symbol search
  /// is free on iOS today (the charts behind it keep their own ProGateView).
  func testOnlyInsightsIsProInMore() {
    let pro = more().flatMap(\.rows).filter(\.isPro).map(\.id)
    XCTAssertEqual(pro, ["insights"])
  }

  func testMoreActions() {
    let sections = more()
    XCTAssertEqual(
      sections.flatMap(\.rows).map(\.action),
      [
        .push(.insights), .push(.reports), .push(.chartBuilder),
        .push(.groups), .push(.friends), .push(.boards),
        .push(.brokers), .push(.settings)
      ])
  }

  func testSocialOffLeavesBoardsOnly() {
    XCTAssertEqual(titles(more(enabled: false)[1]), ["Boards"])
    // Groups need the social graph: the groups switch alone shows nothing.
    XCTAssertEqual(titles(more(enabled: false, groups: true)[1]), ["Boards"])
  }

  func testGroupsOffKeepsFriends() {
    XCTAssertEqual(titles(more(groups: false)[1]), ["Friends", "Boards"])
  }

  func testGroupsBadgeIsTheRowValue() {
    XCTAssertEqual(row("groups", in: more(badge: 2))?.value, "2 new")
    XCTAssertEqual(row("groups", in: more(badge: 1))?.value, "1 new")
    XCTAssertNil(row("groups", in: more(badge: 0))?.value)
  }

  func testGroupsBadgeIsAPluralInPortuguese() {
    let portuguese = Locale(identifier: "pt-PT")
    let social = config(enabled: true, groups: true)
    XCTAssertEqual(
      row("groups", in: MoreHubModel.sections(social: social, groupsBadge: 1, friendsBadge: 0, locale: portuguese))?.value, "1 nova")
    XCTAssertEqual(
      row("groups", in: MoreHubModel.sections(social: social, groupsBadge: 3, friendsBadge: 0, locale: portuguese))?.value, "3 novas")
  }

  /// The More tab badge adds friend requests to group invites, so Friends
  /// shows its share the same way Groups does.
  func testFriendRequestsAreTheFriendsRowValue() {
    XCTAssertEqual(row("friends", in: more(friends: 3))?.value, "3 new")
    XCTAssertEqual(row("friends", in: more(friends: 1))?.value, "1 new")
    XCTAssertNil(row("friends", in: more(friends: 0))?.value)
    XCTAssertNil(row("groups", in: more(friends: 3))?.value, "Friend requests leaked onto Groups")
  }

  func testFriendRequestsAreAPluralInPortuguese() {
    let social = config(enabled: true, groups: true)
    let sections = MoreHubModel.sections(
      social: social, groupsBadge: 0, friendsBadge: 2, locale: Locale(identifier: "pt-PT"))
    XCTAssertEqual(row("friends", in: sections)?.value, "2 novas")
  }

  func testOtherMoreRowsHaveNoValue() {
    XCTAssertEqual(more(badge: 2).flatMap(\.rows).compactMap(\.value), ["2 new"])
    XCTAssertEqual(more(badge: 2, friends: 1).flatMap(\.rows).compactMap(\.value), ["2 new", "1 new"])
  }

  // MARK: - Plan

  func testPlanSectionsAndRows() {
    let sections = PlanHubModel.sections()
    XCTAssertEqual(sections.map { text($0.title) }, ["Goals", "Your future", "Tax"])
    XCTAssertEqual(titles(sections[0]), ["Goals"])
    XCTAssertEqual(
      titles(sections[1]), ["Net worth forecast", "Retirement", "Scenarios", "Simulator", "Grow"])
    XCTAssertEqual(titles(sections[2]), ["Tax strategy"])
  }

  /// Tax strategy stays unmarked: the table says Pro, but its dashboard is
  /// free on iOS today (only profile, losses, fund values and settings are).
  func testPlanProRows() {
    let pro = PlanHubModel.sections().flatMap(\.rows).filter(\.isPro).map(\.id)
    XCTAssertEqual(pro, ["netWorthForecast", "scenarios"])
  }

  func testPlanRowsPush() {
    XCTAssertEqual(
      PlanHubModel.sections().flatMap(\.rows).map(\.action),
      [
        .push(.goals),
        .push(.netWorthForecast), .push(.retirement), .push(.scenarios), .push(.simulator), .push(.grow),
        .push(.tax)
      ])
  }

  // MARK: - Wealth and Today

  func testWealthRows() {
    XCTAssertEqual(
      WealthHubModel.rows.map { text($0.title) },
      ["Rebalancing rules", "Terminal sizing", "Earnings Calendar", "Thesis Watch", "Sector Gains", "Crypto"])
    XCTAssertEqual(
      WealthHubModel.rows.map(\.action),
      [
        .push(.rebalancingRules), .push(.terminalSizing), .present(.earnings), .present(.thesisWatch),
        .present(.sectorGains), .push(.crypto)
      ])
    XCTAssertEqual(WealthHubModel.rows.filter(\.isPro).map(\.id), ["rebalancingRules", "sectorGains"])
  }

  /// Smart screens is the one Pro entry of the menu; its screen gates itself.
  func testWealthMenu() {
    XCTAssertEqual(WealthMenuModel.rows.map(\.action), [.push(.portfolios), .push(.smartScreens)])
    XCTAssertEqual(WealthMenuModel.rows.filter(\.isPro).map(\.id), ["smartScreens"])
  }

  func testMarketsRowsAreFree() {
    XCTAssertEqual(MarketsHubModel.rows.map(\.action), [.push(.retailSentiment), .push(.compareCompanies)])
    XCTAssertTrue(MarketsHubModel.rows.allSatisfy { !$0.isPro })
  }

  func testTodayRowsAreFree() {
    XCTAssertEqual(TodayHubModel.rows.map(\.action), [.push(.economy)])
    XCTAssertTrue(TodayHubModel.rows.allSatisfy { !$0.isPro })
  }

  // MARK: - Every hub

  private var everyRow: [HubRow] {
    more().flatMap(\.rows) + PlanHubModel.sections().flatMap(\.rows) + WealthHubModel.rows
      + WealthMenuModel.rows + MarketsHubModel.rows + TodayHubModel.rows
  }

  /// One home per feature: no two rows, in any tab, do the same thing.
  func testNoFeatureHasTwoRows() {
    for (index, row) in everyRow.enumerated() {
      let twins = everyRow.dropFirst(index + 1).filter { $0.action == row.action }
      XCTAssertTrue(twins.isEmpty, "\(row.id) also has the row \(twins.map(\.id))")
    }
  }

  func testEveryRowHasAUniqueIDAndOneSymbol() {
    let rows = everyRow
    XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    XCTAssertEqual(Set(rows.map(\.systemImage)).count, rows.count)
    // Monochrome outline symbols: no `.fill` variants.
    XCTAssertTrue(rows.allSatisfy { !$0.systemImage.isEmpty && !$0.systemImage.contains(".fill") })
  }

  // MARK: - Taps

  func testFreeUserOnAProRowGetsThePaywallInPlace() {
    let insights = row("insights", in: more())
    XCTAssertEqual(insights?.tap(userIsPro: false), .paywall)
    for id in ["netWorthForecast", "scenarios"] {
      XCTAssertEqual(row(id, in: PlanHubModel.sections())?.tap(userIsPro: false), .paywall, id)
    }
  }

  func testProUserOnAProRowGoesThrough() {
    XCTAssertEqual(row("insights", in: more())?.tap(userIsPro: true), .perform(.push(.insights)))
  }

  func testFreeRowsIgnoreTheEntitlement() {
    XCTAssertEqual(row("reports", in: more())?.tap(userIsPro: false), .perform(.push(.reports)))
  }

  // MARK: - Account row

  func testAccountRowUsesUsernameThenEmail() {
    XCTAssertEqual(MoreHubModel.account(username: "alex", email: "a@b.c"), HubAccount(name: "alex", initial: "A"))
    XCTAssertEqual(MoreHubModel.account(username: "  ", email: "zoe@b.c"), HubAccount(name: "zoe@b.c", initial: "Z"))
    XCTAssertEqual(MoreHubModel.account(username: nil, email: nil), HubAccount(name: nil, initial: "?"))
  }
}
