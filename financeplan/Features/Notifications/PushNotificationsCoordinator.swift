import Combine
import Foundation
import OSLog
import StockPlanShared
import UIKit
import UserNotifications

nonisolated struct PushNotificationRoute: Equatable, Sendable {
  nonisolated enum Kind: String, Equatable, Sendable {
    case targetHit = "target_hit"
    case earningsReminder = "earnings_reminder"
    case openPortfolio = "open_portfolio"
    case taxOpportunity = "tax_harvest_opportunity"
    case watchlistScreen = "watchlist_screen"
    case rebalancing
    /// A portfolio drifted past its targets. Not `rebalancing`, which is an
    /// automation rule firing.
    case rebalanceDrift = "rebalance_drift"
    case budget
    case thesisWatch = "thesis_watch"
    case assistantMessage = "assistant_message"
    case friendRequest = "friend_request"
    case friendAccepted = "friend_accepted"
    /// Never sent by the server: an invite link opened the app.
    case socialInvite = "social_invite"
    case boardReply = "board_reply"
    case boardUpvote = "board_upvote"
    /// A morning or evening market brief went out.
    case marketBrief = "market_brief"
    /// The market settled into fear or greed.
    case marketMood = "market_mood"
    /// A message in a group channel, or an invitation to a group. Also
    /// what group links (`/g/<code>`, `financeplan://groups/…`) route as.
    case groupMessage = "group_message"
    case groupInvite = "group_invite"
    /// You unlocked an achievement while the app was in the background.
    case achievementUnlocked = "achievement_unlocked"
    /// A friend cheered one of your achievements.
    case achievementCongrats = "achievement_congrats"

    /// The `type` a push payload carries. The server calls a budget push
    /// `budget_alert`.
    init?(serverType: String) {
      self.init(rawValue: serverType == "budget_alert" ? Kind.budget.rawValue : serverType)
    }

    var isBoard: Bool { self == .boardReply || self == .boardUpvote }
    var isGroup: Bool { self == .groupMessage || self == .groupInvite }
  }

  let kind: Kind
  let symbol: String?
  let scenario: String?
  let targetID: String?
  let earningsDate: String?
  let leadDays: Int?
  let deepLink: String?
  let opportunityID: String?
  let screenID: String?
  let portfolioListID: String?
  let eventID: String?
  let snapshotID: String?
  let budgetScope: String?
  /// Assistant pushes only. Canonical UUID, or nil to open the default conversation.
  let conversationID: String?
  let messageID: String?
  /// Invite links only.
  let inviteCode: String?
  /// Board pushes only: the post to open.
  let boardPostID: String?
  /// Market brief pushes only: the brief to show, or nil for the latest.
  let marketBriefRef: MarketBriefRef?
  /// Group pushes and links only: what to open.
  let groupLink: GroupDeepLink?

  /// A link that brings in someone new, as opposed to a push to a member.
  var isInviteLink: Bool {
    if case .invite = groupLink { return true }
    return kind == .socialInvite
  }

  nonisolated init(
    kind: Kind,
    symbol: String?,
    scenario: String? = nil,
    targetID: String? = nil,
    earningsDate: String? = nil,
    leadDays: Int? = nil,
    deepLink: String? = nil,
    opportunityID: String? = nil,
    screenID: String? = nil,
    portfolioListID: String? = nil,
    eventID: String? = nil,
    snapshotID: String? = nil,
    budgetScope: String? = nil,
    conversationID: String? = nil,
    messageID: String? = nil,
    inviteCode: String? = nil,
    boardPostID: String? = nil,
    marketBriefRef: MarketBriefRef? = nil,
    groupLink: GroupDeepLink? = nil
  ) {
    self.kind = kind
    self.symbol = symbol
    self.scenario = scenario
    self.targetID = targetID
    self.earningsDate = earningsDate
    self.leadDays = leadDays
    self.deepLink = deepLink
    self.opportunityID = opportunityID
    self.screenID = screenID
    self.portfolioListID = portfolioListID
    self.eventID = eventID
    self.snapshotID = snapshotID
    self.budgetScope = budgetScope
    self.conversationID = conversationID
    self.messageID = messageID
    self.inviteCode = inviteCode
    self.boardPostID = boardPostID
    self.marketBriefRef = marketBriefRef
    self.groupLink = groupLink
  }

  /// Opens the assistant; `conversationID` nil means its default conversation.
  nonisolated static func assistant(conversationID: String?, messageID: String? = nil) -> PushNotificationRoute {
    PushNotificationRoute(
      kind: .assistantMessage,
      symbol: nil,
      deepLink: conversationID.map { "financeplan://assistant/conversations/\($0)" },
      conversationID: conversationID,
      messageID: messageID
    )
  }

  /// Opens the dashboard's market brief card; `ref` nil shows the latest brief.
  nonisolated static func marketBrief(_ ref: MarketBriefRef?, deepLink: String? = nil) -> PushNotificationRoute {
    PushNotificationRoute(kind: .marketBrief, symbol: nil, deepLink: deepLink, marketBriefRef: ref)
  }
}

enum PushNotificationPayloadParser {
  /// `categoryIdentifier` and `threadIdentifier` come from the notification
  /// content; they identify an assistant push even when its custom payload is
  /// missing or malformed, in which case the assistant opens on its default
  /// conversation.
  nonisolated static func parse(
    userInfo: [AnyHashable: Any],
    categoryIdentifier: String? = nil,
    threadIdentifier: String? = nil
  ) -> PushNotificationRoute? {
    let root = normalizeDictionary(userInfo)
    let payload = (root["payload"] as? [String: Any]) ?? root
    let data = (payload["data"] as? [String: Any]) ?? (root["data"] as? [String: Any]) ?? [:]
    let dictionaries = [data, payload, root]

    // `aps` carries the same category/thread when the caller only has userInfo
    // (launch options, a raw payload).
    let aps = root["aps"] as? [String: Any]
    if let assistantRoute = parseAssistant(
      dictionaries: dictionaries,
      categoryIdentifier: normalize(categoryIdentifier) ?? normalize(aps?["category"] as? String),
      threadIdentifier: normalize(threadIdentifier) ?? normalize(aps?["thread-id"] as? String)
    ) {
      return assistantRoute
    }

    if let marketBriefRoute = parseMarketBrief(
      dictionaries: dictionaries,
      categoryIdentifier: normalize(categoryIdentifier) ?? normalize(aps?["category"] as? String),
      threadIdentifier: normalize(threadIdentifier) ?? normalize(aps?["thread-id"] as? String)
    ) {
      return marketBriefRoute
    }

    if isMarketMood(
      dictionaries: dictionaries,
      categoryIdentifier: normalize(categoryIdentifier) ?? normalize(aps?["category"] as? String),
      threadIdentifier: normalize(threadIdentifier) ?? normalize(aps?["thread-id"] as? String)
    ) {
      return PushNotificationRoute(kind: .marketMood, symbol: nil)
    }

    let rawType = stringValue(for: ["type", "notificationType"], in: dictionaries) ?? PushNotificationRoute.Kind.targetHit.rawValue
    let kind = PushNotificationRoute.Kind(serverType: rawType) ?? .targetHit
    let normalizedSymbol = normalize(stringValue(for: ["symbol"], in: dictionaries))

    if (kind == .targetHit || kind == .earningsReminder), normalizedSymbol == nil {
      return nil
    }

    if kind.isGroup {
      let deepLink = normalize(stringValue(for: ["deepLink", "deep_link"], in: dictionaries))
      return PushNotificationRoute(
        kind: kind,
        symbol: nil,
        deepLink: deepLink,
        groupLink: groupLink(
          kind: kind,
          deepLink: deepLink,
          groupID: normalize(stringValue(for: ["groupId", "group_id"], in: dictionaries)),
          channelID: normalize(stringValue(for: ["channelId", "channel_id"], in: dictionaries))
        )
      )
    }

    if kind.isBoard {
      let postID = normalize(stringValue(for: ["postId", "post_id"], in: dictionaries))
      guard let postID, UUID(uuidString: postID) != nil else { return nil }
      return PushNotificationRoute(
        kind: kind,
        symbol: nil,
        deepLink: normalize(stringValue(for: ["deepLink", "deep_link"], in: dictionaries)),
        boardPostID: postID
      )
    }

    let scenario = normalize(stringValue(for: ["scenario"], in: dictionaries))
    let targetID = normalize(stringValue(for: ["targetId", "target_id"], in: dictionaries))
    let earningsDate = normalize(stringValue(for: ["earningsDate", "earnings_date"], in: dictionaries))
    let leadDays = intValue(for: ["leadDays", "lead_days"], in: payload)
    let deepLink = normalize(stringValue(for: ["deepLink", "deep_link"], in: dictionaries))
    let opportunityID = normalize(stringValue(for: ["opportunityId", "opportunity_id"], in: dictionaries))
    let screenID = normalize(stringValue(for: ["screenId", "screen_id"], in: dictionaries))
    let portfolioListID = normalize(stringValue(
      for: ["portfolioListId", "portfolio_list_id", "portfolioId", "portfolio_id"], in: dictionaries))
    let eventID = normalize(stringValue(for: ["eventId", "event_id"], in: dictionaries))
    let snapshotID = normalize(stringValue(for: ["snapshotId", "snapshot_id"], in: dictionaries))
    let budgetScope = normalize(stringValue(for: ["scope"], in: dictionaries))

    return PushNotificationRoute(
      kind: kind,
      symbol: normalizedSymbol,
      scenario: scenario,
      targetID: targetID,
      earningsDate: earningsDate,
      leadDays: leadDays,
      deepLink: deepLink,
      opportunityID: opportunityID,
      screenID: screenID,
      portfolioListID: portfolioListID,
      eventID: eventID,
      snapshotID: snapshotID,
      budgetScope: budgetScope
    )
  }

  /// The push's own link when it parses, else one built from its ids. An
  /// invite push without either still opens the invitations list.
  private nonisolated static func groupLink(
    kind: PushNotificationRoute.Kind,
    deepLink: String?,
    groupID: String?,
    channelID: String?
  ) -> GroupDeepLink? {
    if let deepLink, let url = URL(string: deepLink), let link = GroupDeepLink.parse(url) {
      return link
    }
    if kind == .groupInvite { return .invitations }
    guard let groupID = groupID.flatMap(UUID.init(uuidString:)) else { return nil }
    guard let channelID = channelID.flatMap(UUID.init(uuidString:)) else { return .group(groupID) }
    return .channel(groupID: groupID, channelID: channelID)
  }

  private nonisolated static func parseAssistant(
    dictionaries: [[String: Any]],
    categoryIdentifier: String?,
    threadIdentifier: String?
  ) -> PushNotificationRoute? {
    let rawType = normalize(stringValue(for: ["type", "notificationType"], in: dictionaries))
    let link = AssistantDeepLink.parse(stringValue(for: ["deepLink", "deep_link"], in: dictionaries))
    let threadConversationID = AssistantDeepLink.conversationID(fromThread: threadIdentifier)
    let isAssistant = categoryIdentifier == AssistantDeepLink.category
      || rawType == AssistantDeepLink.payloadType
      || (rawType == nil && (link != nil || threadConversationID != nil))
    guard isAssistant else { return nil }

    let conversationID = AssistantDeepLink.normalizedConversationID(
      stringValue(for: ["conversationId", "conversation_id"], in: dictionaries)
    ) ?? link?.conversationID ?? threadConversationID
    let messageID = AssistantDeepLink.normalizedConversationID(
      stringValue(for: ["messageId", "message_id"], in: dictionaries)
    )
    return .assistant(conversationID: conversationID, messageID: messageID)
  }

  /// Category `MARKET_BRIEF`, thread `market-brief`, `type: market_brief` or
  /// a `financeplan://market/brief` link. The brief comes from `slot` and
  /// `tradingDate`, falling back to the link's query; neither means "latest".
  private nonisolated static func parseMarketBrief(
    dictionaries: [[String: Any]],
    categoryIdentifier: String?,
    threadIdentifier: String?
  ) -> PushNotificationRoute? {
    let rawType = normalize(stringValue(for: ["type", "notificationType"], in: dictionaries))
    let rawLink = normalize(stringValue(for: ["deepLink", "deep_link"], in: dictionaries))
    let link = MarketBriefDeepLink.parse(rawLink)
    let isMarketBrief = categoryIdentifier == MarketBriefDeepLink.category
      || threadIdentifier == MarketBriefDeepLink.threadIdentifier
      || rawType == MarketBriefDeepLink.payloadType
      || (rawType == nil && link != nil)
    guard isMarketBrief else { return nil }

    let ref = MarketBriefDeepLink.ref(
      slot: stringValue(for: ["slot"], in: dictionaries),
      date: stringValue(for: ["tradingDate", "trading_date", "date"], in: dictionaries)
    ) ?? link?.ref
    return .marketBrief(ref, deepLink: rawLink)
  }

  /// Category `MARKET_MOOD`, thread `market-mood`, `type: market_mood` or a
  /// `financeplan://market/mood` link.
  private nonisolated static func isMarketMood(
    dictionaries: [[String: Any]],
    categoryIdentifier: String?,
    threadIdentifier: String?
  ) -> Bool {
    let rawType = normalize(stringValue(for: ["type", "notificationType"], in: dictionaries))
    return categoryIdentifier == MarketMoodDeepLink.category
      || threadIdentifier == MarketMoodDeepLink.threadIdentifier
      || rawType == MarketMoodDeepLink.payloadType
      || (rawType == nil && MarketMoodDeepLink.matches(stringValue(for: ["deepLink", "deep_link"], in: dictionaries)))
  }

  private nonisolated static func normalizeDictionary(_ dictionary: [AnyHashable: Any]) -> [String: Any] {
    Dictionary(uniqueKeysWithValues: dictionary.compactMap { key, value in
      guard let key = key as? String else { return nil }
      return (key, value)
    })
  }

  private nonisolated static func stringValue(for keys: [String], in dictionary: [String: Any]) -> String? {
    for key in keys {
      if let string = dictionary[key] as? String {
        return string
      }
    }
    return nil
  }

  private nonisolated static func stringValue(for keys: [String], in dictionaries: [[String: Any]]) -> String? {
    for dictionary in dictionaries {
      if let value = stringValue(for: keys, in: dictionary) {
        return value
      }
    }
    return nil
  }

  private nonisolated static func intValue(for keys: [String], in dictionary: [String: Any]) -> Int? {
    for key in keys {
      if let int = dictionary[key] as? Int {
        return int
      }
      if let string = dictionary[key] as? String, let int = Int(string) {
        return int
      }
    }
    return nil
  }

  private nonisolated static func normalize(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

enum PushNotificationUserAction: Equatable {
  case openStock
  case openPortfolio
}

protocol PushPermissionProviding: Sendable {
  func requestAuthorization() async throws -> Bool
  func currentAuthorizationStatus() async -> PushAuthorizationStatus
}

struct SystemPushPermissionProvider: PushPermissionProviding, @unchecked Sendable {
  private let center: UNUserNotificationCenter

  init(center: UNUserNotificationCenter = .current()) {
    self.center = center
  }

  func requestAuthorization() async throws -> Bool {
    try await center.requestAuthorization(options: [.alert, .badge, .sound])
  }

  func currentAuthorizationStatus() async -> PushAuthorizationStatus {
    let settings = await center.notificationSettings()
    switch settings.authorizationStatus {
    case .authorized:
      return .authorized
    case .ephemeral, .provisional:
      return .provisional
    case .denied:
      return .denied
    case .notDetermined:
      return .notDetermined
    @unknown default:
      return .notDetermined
    }
  }
}

protocol PushRemoteNotificationsRegistering: Sendable {
  @MainActor
  func registerForRemoteNotifications()
  func openSystemSettings()
}

struct SystemPushRemoteNotificationsRegistrar: PushRemoteNotificationsRegistering, Sendable {
  @MainActor
  func registerForRemoteNotifications() {
    UIApplication.shared.registerForRemoteNotifications()
  }

  func openSystemSettings() {
    guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else {
      return
    }

    Task { @MainActor in
      _ = await UIApplication.shared.open(settingsURL)
    }
  }
}

@MainActor
final class PushNotificationsCoordinator: ObservableObject {
  nonisolated deinit {}

  private static let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
    category: "PushNotificationsUX"
  )

  @Published private(set) var authorizationStatus: PushAuthorizationStatus = .notDetermined
  @Published private(set) var isOptedIn: Bool = false
  @Published private(set) var earningsAlertsEnabled: Bool = false
  @Published private(set) var isEarningsAlertsLoading: Bool = false
  @Published var showPostLoginExplainer = false
  @Published private(set) var lastErrorMessage: String?
  @Published private(set) var earningsAlertsErrorMessage: String?
  @Published private(set) var pendingNotificationRoute: PushNotificationRoute?
  /// What the assistant screen shows right now; drives the foreground rule and
  /// whether a tap presents the assistant or acts on the one already open.
  private(set) var assistantPresence = AssistantPresence.hidden
  /// Instructions for the assistant screen already on screen.
  let assistantCommands = PassthroughSubject<AssistantInPlaceCommand, Never>()
  private var assistantPresenceToken: UUID?

  private let service: PushNotificationsServicing
  private let permissionProvider: PushPermissionProviding
  private let remoteRegistrar: PushRemoteNotificationsRegistering
  private let sessionStore: AuthSessionStoring
  private let userDefaults: UserDefaults
  private let environmentResolver: () -> PushAPNSEnvironment

  private var currentUserID: String = ""
  private var deviceToken: String?

  init(
    service: PushNotificationsServicing,
    permissionProvider: PushPermissionProviding = SystemPushPermissionProvider(),
    remoteRegistrar: PushRemoteNotificationsRegistering = SystemPushRemoteNotificationsRegistrar(),
    sessionStore: AuthSessionStoring,
    userDefaults: UserDefaults = .standard,
    environmentResolver: @escaping () -> PushAPNSEnvironment = PushNotificationsCoordinator.resolveAPNSEnvironment
  ) {
    self.service = service
    self.permissionProvider = permissionProvider
    self.remoteRegistrar = remoteRegistrar
    self.sessionStore = sessionStore
    self.userDefaults = userDefaults
    self.environmentResolver = environmentResolver
  }

  func handleAuthenticatedSessionBecameActive() {
    Task {
      currentUserID = await normalized(sessionStore.currentUserID)
      guard !currentUserID.isEmpty else {
        return
      }

      isOptedIn = optedInUsers.contains(currentUserID)

      await refreshAuthorizationStatus()
      await loadEarningsPreferencesIfPossible()

      if authorizationStatus == .notDetermined, !hasSeenExplainer(for: currentUserID) {
        showPostLoginExplainer = true
        return
      }

      if isOptedIn {
        if authorizationStatus == .authorized || authorizationStatus == .provisional {
          remoteRegistrar.registerForRemoteNotifications()
          await syncDeviceTokenIfPossible()
        } else if authorizationStatus == .denied {
          await deactivateCurrentTokenBestEffort()
        }
      }
    }
  }

  func handleSessionWillInvalidate() {
    Task {
      await deactivateCurrentTokenBestEffort()
    }
  }

  func handleSessionDidInvalidate() {
    showPostLoginExplainer = false
    currentUserID = ""
    isOptedIn = false
    earningsAlertsEnabled = false
    earningsAlertsErrorMessage = nil
  }

  func refreshAuthorizationStatus() async {
    authorizationStatus = await permissionProvider.currentAuthorizationStatus()
  }

  func didRegisterForRemoteNotifications(deviceTokenData: Data) {
    deviceToken = deviceTokenData.map { String(format: "%02x", $0) }.joined()
    Task {
      await syncDeviceTokenIfPossible()
    }
  }

  func didFailToRegisterForRemoteNotifications(error: any Error) {
    lastErrorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to register for push notifications."
  }

  func handleIncomingRemoteNotification(
    userInfo: [AnyHashable: Any],
    userAction: PushNotificationUserAction = .openStock
  ) {
    guard let parsedRoute = PushNotificationPayloadParser.parse(userInfo: userInfo) else {
      Self.logger.warning("push.route parse_failed")
      return
    }

    handleIncomingRoute(parsedRoute, userAction: userAction)
  }

  func handleIncomingRoute(
    _ parsedRoute: PushNotificationRoute,
    userAction: PushNotificationUserAction = .openStock
  ) {
    let route: PushNotificationRoute = switch userAction {
    case _ where [PushNotificationRoute.Kind.assistantMessage, .friendRequest, .friendAccepted, .socialInvite, .boardReply, .boardUpvote, .marketBrief, .groupMessage, .groupInvite]
      .contains(parsedRoute.kind):
      parsedRoute
    case .openStock:
      parsedRoute
    case .openPortfolio:
      PushNotificationRoute(
        kind: .openPortfolio,
        symbol: parsedRoute.symbol,
        scenario: parsedRoute.scenario,
        targetID: parsedRoute.targetID,
        earningsDate: parsedRoute.earningsDate,
        leadDays: parsedRoute.leadDays,
        deepLink: parsedRoute.deepLink,
        screenID: parsedRoute.screenID,
        portfolioListID: parsedRoute.portfolioListID,
        eventID: parsedRoute.eventID
      )
    }

    pendingNotificationRoute = route
    Self.logger.info(
      "push.route queued kind=\(route.kind.rawValue, privacy: .public) symbol=\(route.symbol ?? "-", privacy: .public) action=\(String(describing: userAction), privacy: .public)"
    )
  }

  /// Handles `financeplan://assistant/...`, `financeplan://market/brief`,
  /// `financeplan://market/mood`, board and invite links. Returns false for other URLs so other handlers can take them.
  @discardableResult
  func handleDeepLink(_ url: URL) -> Bool {
    if let link = MarketBriefDeepLink.parse(url) {
      Self.logger.info("push.route deep_link destination=market_brief has_brief=\(link.ref != nil, privacy: .public)")
      handleIncomingRoute(.marketBrief(link.ref, deepLink: url.absoluteString))
      return true
    }
    if MarketMoodDeepLink.matches(url) {
      Self.logger.info("push.route deep_link destination=market_mood")
      handleIncomingRoute(PushNotificationRoute(kind: .marketMood, symbol: nil))
      return true
    }
    if let link = GroupDeepLink.parse(url) {
      Self.logger.info("push.route deep_link destination=groups")
      let kind: PushNotificationRoute.Kind = if case .channel = link { .groupMessage } else { .groupInvite }
      handleIncomingRoute(PushNotificationRoute(kind: kind, symbol: nil, deepLink: url.absoluteString, groupLink: link))
      return true
    }
    if let postID = BoardDeepLink.postID(from: url) {
      Self.logger.info("push.route deep_link destination=board_post")
      handleIncomingRoute(PushNotificationRoute(kind: .boardReply, symbol: nil, deepLink: url.absoluteString, boardPostID: postID.uuidString))
      return true
    }
    if case let .invite(code) = SocialDeepLink.parse(url) {
      Self.logger.info("push.route deep_link destination=social_invite")
      handleIncomingRoute(PushNotificationRoute(kind: .socialInvite, symbol: nil, inviteCode: code))
      return true
    }
    guard let link = AssistantDeepLink.parse(url) else { return false }
    Self.logger.info("push.route deep_link destination=assistant has_conversation=\(link.conversationID != nil, privacy: .public)")
    handleIncomingRoute(.assistant(conversationID: link.conversationID))
    return true
  }

  // MARK: Assistant presence

  /// Called by the assistant screen when it appears and whenever its
  /// conversation changes. The token keeps a stale disappear from clearing a
  /// newer screen's state.
  func assistantPresenceChanged(token: UUID, conversationID: String?) {
    assistantPresenceToken = token
    assistantPresence = AssistantPresence(
      isVisible: true,
      conversationID: AssistantDeepLink.normalizedConversationID(conversationID) ?? conversationID
    )
  }

  func assistantDidDisappear(token: UUID) {
    guard assistantPresenceToken == token else { return }
    assistantPresenceToken = nil
    assistantPresence = .hidden
  }

  /// Decides what a routed assistant push or link does given what is on screen.
  /// Acts on an open assistant directly; `.present` is left to the caller.
  func resolveAssistantOpen(conversationID: String?) -> AssistantOpenDecision {
    let decision = AssistantPushRouting.openDecision(conversationID: conversationID, presence: assistantPresence)
    switch decision {
    case let .switchVisible(id):
      assistantCommands.send(.open(conversationID: id))
    case let .refreshVisible(id):
      assistantCommands.send(.refresh(conversationID: id))
    case .present, .keepVisible:
      break
    }
    return decision
  }

  /// Foreground rule: a banner unless the user is reading that conversation,
  /// in which case the thread is refetched and nothing is shown.
  func foregroundPresentationOptions(for route: PushNotificationRoute?) -> UNNotificationPresentationOptions {
    let defaultOptions: UNNotificationPresentationOptions = [.banner, .list, .sound]
    guard let route, route.kind == .assistantMessage else { return defaultOptions }
    switch AssistantPushRouting.foregroundDecision(conversationID: route.conversationID, presence: assistantPresence) {
    case .showBanner:
      return defaultOptions
    case let .refreshThread(id):
      Self.logger.info("push.analytics delivered source=foreground kind=assistant_message action=refresh_thread")
      assistantCommands.send(.refresh(conversationID: id))
      return []
    }
  }

  /// The waiting route, unless the app is locked. A push or link can arrive
  /// before the scene is active, so the lock is decided here first.
  func nextRoute(lock: AppLockManaging, isAuthenticated: Bool?, isLockEnabled: Bool) -> PushNotificationRoute? {
    lock.lockIfNeeded(isAuthenticated: isAuthenticated, isEnabled: isLockEnabled)
    guard isAuthenticated == true, !lock.isLocked else { return nil }
    return consumePendingNotificationRoute()
  }

  /// Drops the waiting route: it was for the account that is gone. When that
  /// account never got in, as with a saved session refused at launch, an
  /// invite link stays for whoever signs in next.
  func sessionDidEnd(whileSignedIn: Bool) {
    guard let route = pendingNotificationRoute else { return }
    if whileSignedIn || !route.isInviteLink {
      pendingNotificationRoute = nil
    }
  }

  /// Fires once a new route can be consumed. `@Published` announces a value
  /// before it stores it: without the hop, each push opened the one before it.
  private(set) lazy var routeArrivals = $pendingNotificationRoute
    .compactMap(\.self)
    .receive(on: DispatchQueue.main)
    .eraseToAnyPublisher()

  func consumePendingNotificationRoute() -> PushNotificationRoute? {
    defer { pendingNotificationRoute = nil }
    return pendingNotificationRoute
  }

  func enableFromExplainer() async {
    let userID = await normalized(sessionStore.currentUserID)
    guard !userID.isEmpty else {
      return
    }

    markExplainerSeen(for: userID)
    setOptIn(true, for: userID)
    showPostLoginExplainer = false

    await requestPermissionFlow()
  }

  func dismissExplainer() {
    Task {
      let userID = await normalized(sessionStore.currentUserID)
      guard !userID.isEmpty else {
        showPostLoginExplainer = false
        return
      }

      markExplainerSeen(for: userID)
      setOptIn(false, for: userID)
      showPostLoginExplainer = false
    }
  }

  func setNotificationsEnabled(_ enabled: Bool) async {
    let userID = await normalized(sessionStore.currentUserID)
    guard !userID.isEmpty else {
      return
    }

    setOptIn(enabled, for: userID)
    markExplainerSeen(for: userID)

    if enabled {
      await refreshAuthorizationStatus()
      if authorizationStatus == .denied {
        remoteRegistrar.openSystemSettings()
        return
      }
      await requestPermissionFlow()
    } else {
      await deactivateCurrentTokenBestEffort()
      earningsAlertsEnabled = false
    }
  }

  /// For a switch that needs push notifications: turns them on, asking for
  /// permission when needed, and returns whether iOS will show them. The opt-in
  /// alone does not say so. It is recorded before iOS asks, and a refusal keeps it.
  func ensureNotificationsAllowed() async -> Bool {
    await refreshAuthorizationStatus()
    if !isOptedIn || !canShowNotifications {
      await setNotificationsEnabled(true)
    }
    return isOptedIn && canShowNotifications
  }

  private var canShowNotifications: Bool {
    authorizationStatus == .authorized || authorizationStatus == .provisional
  }

  func loadEarningsPreferencesIfPossible() async {
    let userID = await normalized(sessionStore.currentUserID)
    guard !userID.isEmpty else {
      return
    }

    isEarningsAlertsLoading = true
    defer { isEarningsAlertsLoading = false }

    do {
      let preferences = try await service.fetchEarningsPreferences()
      earningsAlertsEnabled = preferences.enabled
      earningsAlertsErrorMessage = nil
    } catch {
      earningsAlertsErrorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to load earnings reminders."
    }
  }

  func setEarningsAlertsEnabled(_ enabled: Bool) async {
    let userID = await normalized(sessionStore.currentUserID)
    guard !userID.isEmpty else {
      return
    }

    if enabled, !isOptedIn {
      await setNotificationsEnabled(true)
    }

    guard isOptedIn else {
      earningsAlertsEnabled = false
      return
    }

    isEarningsAlertsLoading = true
    defer { isEarningsAlertsLoading = false }

    do {
      let preferences = try await service.updateEarningsPreferences(enabled: enabled)
      earningsAlertsEnabled = preferences.enabled
      earningsAlertsErrorMessage = nil
    } catch {
      earningsAlertsErrorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to update earnings reminders."
    }
  }

  func deactivateCurrentTokenBestEffort() async {
    guard let token = deviceToken, !token.isEmpty else {
      return
    }

    do {
      try await service.deactivateDevice(deviceToken: token)
    } catch {
      // Best-effort by design; keep session/logout flow uninterrupted.
    }
  }

  var statusDescription: String {
    switch authorizationStatus {
    case .authorized:
      return "Authorized"
    case .provisional:
      return "Provisional"
    case .denied:
      return "Denied"
    case .notDetermined:
      return "Not determined"
    }
  }

  private func requestPermissionFlow() async {
    do {
      _ = try await permissionProvider.requestAuthorization()
      await refreshAuthorizationStatus()
      if authorizationStatus == .authorized || authorizationStatus == .provisional {
        remoteRegistrar.registerForRemoteNotifications()
        await syncDeviceTokenIfPossible()
      } else {
        await deactivateCurrentTokenBestEffort()
      }
    } catch {
      lastErrorMessage = (error as? LocalizedError)?.errorDescription ?? "Notification permission request failed."
    }
  }

  private func syncDeviceTokenIfPossible() async {
    guard let token = deviceToken, !token.isEmpty else {
      return
    }

    let userID = await normalized(sessionStore.currentUserID)
    guard !userID.isEmpty else {
      return
    }

    guard optedInUsers.contains(userID) else {
      return
    }

    guard authorizationStatus == .authorized || authorizationStatus == .provisional else {
      return
    }

    do {
      _ = try await service.registerDevice(
        deviceToken: token,
        apnsEnvironment: environmentResolver(),
        authorizationStatus: authorizationStatus
      )
      currentUserID = userID
      isOptedIn = true
      lastErrorMessage = nil
    } catch {
      lastErrorMessage = (error as? LocalizedError)?.errorDescription ?? "Failed to sync push token."
    }
  }

  private func normalized(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func hasSeenExplainer(for userID: String) -> Bool {
    explainerSeenUsers.contains(userID)
  }

  private func markExplainerSeen(for userID: String) {
    var users = explainerSeenUsers
    users.insert(userID)
    userDefaults.set(Array(users), forKey: Self.explainerSeenUserIDsKey)
  }

  private func setOptIn(_ enabled: Bool, for userID: String) {
    var users = optedInUsers
    if enabled {
      users.insert(userID)
    } else {
      users.remove(userID)
    }
    userDefaults.set(Array(users), forKey: Self.optedInUserIDsKey)
    isOptedIn = enabled
  }

  private var explainerSeenUsers: Set<String> {
    Set(userDefaults.stringArray(forKey: Self.explainerSeenUserIDsKey) ?? [])
  }

  private var optedInUsers: Set<String> {
    Set(userDefaults.stringArray(forKey: Self.optedInUserIDsKey) ?? [])
  }

  private static let explainerSeenUserIDsKey = "push_notifications_explainer_seen_user_ids"
  private static let optedInUserIDsKey = "push_notifications_opted_in_user_ids"

  nonisolated static func resolveAPNSEnvironment() -> PushAPNSEnvironment {
    #if targetEnvironment(simulator)
      return .development
    #else
      guard
        let provisioningProfileURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
        let data = try? Data(contentsOf: provisioningProfileURL),
        let source = String(data: data, encoding: .utf8),
        let plistStart = source.range(of: "<plist"),
        let plistEnd = source.range(of: "</plist>"),
        plistStart.lowerBound < plistEnd.upperBound
      else {
        return .production
      }

      let plistString = String(source[plistStart.lowerBound..<plistEnd.upperBound])
      guard
        let plistData = plistString.data(using: .utf8),
        let raw = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
        let entitlements = raw["Entitlements"] as? [String: Any],
        let environment = (entitlements["aps-environment"] ?? entitlements["com.apple.developer.aps-environment"]) as? String
      else {
        return .production
      }

      return environment == "development" ? .development : .production
    #endif
  }
}
