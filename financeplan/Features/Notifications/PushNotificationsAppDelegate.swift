import Factory
import OSLog
import UIKit
import UserNotifications

final class PushNotificationsAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  nonisolated deinit {}

  private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
    category: "PushNotificationsUX"
  )

  private enum ActionID {
    static let viewStock = "VIEW_TARGET_STOCK"
    static let openPortfolio = "OPEN_PORTFOLIO"
  }

  private enum CategoryID {
    static let targetAlert = "TARGET_ALERT"
    static let earningsReminder = "EARNINGS_REMINDER"
    static let assistantMessage = AssistantDeepLink.category
    static let marketBrief = MarketBriefDeepLink.category
    static let marketMood = MarketMoodDeepLink.category
    static let groupMessage = GroupDeepLink.messageCategory
    static let groupInvite = GroupDeepLink.inviteCategory
  }

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    registerNotificationCategories()
    // The app's only delegate, so it also starts the Facebook SDK (a no-op
    // until FACEBOOK_APP_ID is set).
    FacebookConnect.applicationDidFinishLaunching(application, launchOptions: launchOptions)

    if let remoteNotification = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
      let route = PushNotificationPayloadParser.parse(userInfo: remoteNotification)
      logger.info(
        "push.analytics delivered source=launch kind=\(route?.kind.rawValue ?? "unknown", privacy: .public) symbol=\(route?.symbol ?? "-", privacy: .public)"
      )
      if let route {
        Task { @MainActor in
          Container.shared.pushNotificationsCoordinator().handleIncomingRoute(route)
        }
      }
    }

    return true
  }

  func application(
    _: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    Task { @MainActor in
      Container.shared.pushNotificationsCoordinator().didRegisterForRemoteNotifications(deviceTokenData: deviceToken)
    }
  }

  func application(
    _: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: any Error
  ) {
    Task { @MainActor in
      Container.shared.pushNotificationsCoordinator().didFailToRegisterForRemoteNotifications(error: error)
    }
  }

  nonisolated func userNotificationCenter(
    _: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    let content = notification.request.content
    let route = PushNotificationPayloadParser.parse(
      userInfo: content.userInfo,
      categoryIdentifier: content.categoryIdentifier,
      threadIdentifier: content.threadIdentifier
    )
    logger.info(
      "push.analytics delivered source=foreground kind=\(route?.kind.rawValue ?? "unknown", privacy: .public) symbol=\(route?.symbol ?? "-", privacy: .public)"
    )
    // An assistant message never navigates on arrival: it shows a banner (or
    // refreshes the thread being read) and opens only on tap.
    if route?.kind == .assistantMessage {
      return await MainActor.run {
        Container.shared.pushNotificationsCoordinator().foregroundPresentationOptions(for: route)
      }
    }
    // A new brief never pulls the reader to the dashboard on arrival: it shows
    // a banner, and a card already on screen refreshes. A tap opens it.
    if route?.kind == .marketBrief {
      await MainActor.run {
        Container.shared.marketBriefRouter().notePublished()
      }
      return [.banner, .list, .sound]
    }
    // Nor does a market mood alert. A tap opens Markets.
    if route?.kind == .marketMood { return [.banner, .list, .sound] }
    // Group pushes never navigate on arrival either. A message for the
    // channel on screen shows nothing: it is already there, live.
    if let route, route.kind.isGroup {
      return await MainActor.run {
        let store = Container.shared.groupsStore()
        if case let .channel(_, channelID) = route.groupLink, store.isViewing(channelID: channelID) {
          return []
        }
        store.refreshSoon()
        return [.banner, .list, .sound]
      }
    }
    if let route {
      await MainActor.run {
        Container.shared.pushNotificationsCoordinator().handleIncomingRoute(route)
      }
    }
    return [.banner, .list, .sound]
  }

  nonisolated func userNotificationCenter(
    _: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let content = response.notification.request.content
    let route = PushNotificationPayloadParser.parse(
      userInfo: content.userInfo,
      categoryIdentifier: content.categoryIdentifier,
      threadIdentifier: content.threadIdentifier
    )
    logger.info(
      "push.analytics tapped action_id=\(response.actionIdentifier, privacy: .public) kind=\(route?.kind.rawValue ?? "unknown", privacy: .public) symbol=\(route?.symbol ?? "-", privacy: .public)"
    )

    let userAction: PushNotificationUserAction? = {
      switch response.actionIdentifier {
      case UNNotificationDefaultActionIdentifier, ActionID.viewStock:
        .openStock
      case ActionID.openPortfolio:
        .openPortfolio
      case UNNotificationDismissActionIdentifier:
        nil
      default:
        nil
      }
    }()

    if let userAction, let route {
      Task { @MainActor in
        Container.shared.pushNotificationsCoordinator().handleIncomingRoute(
          route,
          userAction: userAction
        )
      }
    }
    completionHandler()
  }

  private func registerNotificationCategories() {
    let viewAction = UNNotificationAction(
      identifier: ActionID.viewStock,
      title: "View Stock",
      options: [.foreground]
    )
    let portfolioAction = UNNotificationAction(
      identifier: ActionID.openPortfolio,
      title: "Open Portfolio",
      options: [.foreground]
    )

    let targetCategory = UNNotificationCategory(
      identifier: CategoryID.targetAlert,
      actions: [viewAction, portfolioAction],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )
    let earningsCategory = UNNotificationCategory(
      identifier: CategoryID.earningsReminder,
      actions: [viewAction, portfolioAction],
      intentIdentifiers: [],
      options: [.customDismissAction]
    )
    // No actions: a tap opens the conversation. Registered so the system
    // knows the category and groups by the backend's `assistant-<id>` thread.
    let assistantCategory = UNNotificationCategory(
      identifier: CategoryID.assistantMessage,
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    // No actions either: a tap opens the dashboard on that brief. Grouped by
    // the backend's `market-brief` thread.
    let marketBriefCategory = UNNotificationCategory(
      identifier: CategoryID.marketBrief,
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    let marketMoodCategory = UNNotificationCategory(
      identifier: CategoryID.marketMood,
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    // A tap opens the channel, or the invitations. Message pushes thread
    // by the backend's `group-channel-<id>`, so a busy channel stacks.
    let groupMessageCategory = UNNotificationCategory(
      identifier: CategoryID.groupMessage,
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    let groupInviteCategory = UNNotificationCategory(
      identifier: CategoryID.groupInvite,
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    UNUserNotificationCenter.current().setNotificationCategories([
      targetCategory, earningsCategory, assistantCategory, marketBriefCategory, marketMoodCategory, groupMessageCategory, groupInviteCategory
    ])
  }
}
