import Foundation
import StockPlanShared
import Testing
@testable import financeplan

/// Answers when told to, with what the server had when it was asked.
@MainActor
private final class HeldOnboardingClient: OnboardingClientProtocol {
  nonisolated deinit {}

  var answer: OnboardingStateDTO
  var isHoldingReads = false
  var isHoldingWrites = false
  private(set) var reads = 0
  private(set) var patches: [OnboardingPatchRequest] = []

  init(_ answer: OnboardingStateDTO) { self.answer = answer }

  func get() async throws -> OnboardingStateDTO {
    reads += 1
    let answer = self.answer
    while isHoldingReads { await Task.yield() }
    return answer
  }

  func patch(_ request: OnboardingPatchRequest) async throws -> OnboardingStateDTO {
    patches.append(request)
    let answer = self.answer
    while isHoldingWrites { await Task.yield() }
    return answer
  }
}

nonisolated private final class InMemorySecureStore: SecureStringStoring, @unchecked Sendable {
  private var values: [String: String] = [:]

  func string(for key: String) throws -> String? { values[key] }
  func setString(_ value: String, for key: String) throws { values[key] = value }
  func removeValue(for key: String) throws { values.removeValue(forKey: key) }
}

/// The app's own stores and a counter, as the root view uses them.
@MainActor
private final class Phone {
  nonisolated deinit {}

  let sessionStore: UserDefaultsAuthSessionStore
  let client: HeldOnboardingClient
  let onboarding: OnboardingStateStore
  let counter = SignInCounter()
  private(set) var deviceAnswers: [Bool] = []

  init(serverHas answer: OnboardingStateDTO) throws {
    let suite = "SignInRouterTests"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    sessionStore = UserDefaultsAuthSessionStore(defaults: defaults, secureStore: InMemorySecureStore())
    client = HeldOnboardingClient(answer)
    onboarding = OnboardingStateStore(client: client)
  }

  /// The router for the sign-in that lasts now.
  func router() -> SignInRouter {
    let signIn = counter.current
    return SignInRouter(
      sessionStore: sessionStore, onboarding: onboarding, isCurrent: { [counter] in counter.isCurrent(signIn) }
    )
  }

  /// Returns the work that finds out where the user lands.
  func signIn(_ userID: String) -> Task<SignInRouter.Route?, Never> {
    sessionStore.setCurrentUserID(userID)
    counter.advance()
    let router = router()
    return Task { await router.route(onDeviceAnswer: { self.deviceAnswers.append($0) }) }
  }

  func signOut() {
    sessionStore.clearSession()
    counter.advance()
    onboarding.reset()
  }

  func hasFinishedOnboarding(_ userID: String) -> Bool {
    sessionStore.hasCompletedInitialStockImport(for: userID)
      && sessionStore.hasCompletedOnboardingQuestionnaire(for: userID)
  }
}

/// Gives up after a while: the expectations then say what is missing.
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
  for _ in 0..<10_000 {
    if condition() { return }
    await Task.yield()
  }
}

private let finished = OnboardingStateDTO(funnelStep: "done", funnelCompletedAt: Date(timeIntervalSince1970: 1_800_000_000))
private let untracked = OnboardingStateDTO()
private let atPaywall = OnboardingStateDTO(funnelStep: "paywall")

@Suite("Sign-in router", .serialized)
@MainActor
struct SignInRouterTests {
  @Test("A finished funnel goes Home and is remembered on the device")
  func finishedFunnel() async throws {
    let phone = try Phone(serverHas: finished)
    let route = await phone.signIn("user-1").value
    #expect(route == SignInRouter.Route(userID: "user-1", requiresQuestionnaire: false, requiresImport: false))
    #expect(phone.deviceAnswers == [false])
    #expect(phone.hasFinishedOnboarding("user-1"))
    #expect(phone.client.patches.isEmpty)
    #expect(phone.onboarding.state == finished)
  }

  @Test("A funnel finished on this device only is completed on the server")
  func repairsTheServer() async throws {
    let phone = try Phone(serverHas: untracked)
    phone.sessionStore.markInitialStockImportCompleted(for: "user-1")
    let route = await phone.signIn("user-1").value
    #expect(route == SignInRouter.Route(userID: "user-1", requiresQuestionnaire: false, requiresImport: false))
    #expect(phone.deviceAnswers == [true])
    #expect(phone.client.patches.map(\.funnelCompleted) == [true])
  }

  @Test("A funnel left at the paywall resumes there")
  func resumesAtThePaywall() async throws {
    let phone = try Phone(serverHas: atPaywall)
    let route = await phone.signIn("user-1").value
    #expect(route == SignInRouter.Route(userID: "user-1", requiresQuestionnaire: true, requiresImport: true))
    #expect(phone.client.patches.isEmpty)
    #expect(phone.hasFinishedOnboarding("user-1") == false)
  }

  @Test("An answer for the last user does nothing once the next one is in", arguments: ["user-2", "user-1"])
  func lateAnswer(_ next: String) async throws {
    for answer in [finished, untracked, atPaywall] {
      let phone = try Phone(serverHas: answer)
      // With an untracked funnel, this is what makes the router write to the server.
      phone.sessionStore.markInitialStockImportCompleted(for: "user-1")
      phone.client.isHoldingReads = true
      let old = phone.signIn("user-1")
      await waitUntil { phone.client.reads == 1 }

      phone.signOut()
      phone.client.answer = OnboardingStateDTO(funnelStep: "import")
      let new = phone.signIn(next)
      await waitUntil { phone.client.reads == 2 }
      phone.client.isHoldingReads = false
      let oldRoute = await old.value
      let newRoute = await new.value

      #expect(oldRoute == nil)
      #expect(newRoute == SignInRouter.Route(userID: next, requiresQuestionnaire: false, requiresImport: true))
      #expect(phone.client.reads == 2)
      #expect(phone.client.patches.isEmpty)
      #expect(phone.sessionStore.hasCompletedOnboardingQuestionnaire(for: "user-1") == false)
      #expect(phone.sessionStore.hasCompletedOnboardingQuestionnaire(for: next) == false)
      #expect(phone.onboarding.state?.funnelStep == "import")
    }
  }

  @Test("A sign-out during the write to the server leaves no route")
  func signOutDuringTheRepair() async throws {
    let phone = try Phone(serverHas: untracked)
    phone.sessionStore.markInitialStockImportCompleted(for: "user-1")
    phone.client.isHoldingWrites = true
    let old = phone.signIn("user-1")
    await waitUntil { phone.client.patches.count == 1 }
    #expect(phone.client.patches.count == 1)

    phone.signOut()
    phone.client.isHoldingWrites = false

    let route = await old.value
    #expect(route == nil)
    #expect(phone.onboarding.state == nil)
  }

  @Test("A sign-in that is over before it starts asks nothing")
  func overAtOnce() async throws {
    let phone = try Phone(serverHas: finished)
    let old = phone.signIn("user-1")
    phone.signOut()
    let route = await old.value
    #expect(route == nil)
    #expect(phone.deviceAnswers.isEmpty)
    #expect(phone.client.reads == 0)
  }

  @Test("Finishing the questionnaire and the import is stored on the device and the server")
  func finishing() async throws {
    let phone = try Phone(serverHas: atPaywall)
    phone.sessionStore.setCurrentUserID("user-1")
    phone.sessionStore.markOnboardingQuestionnaireRequired(for: "user-1")

    let goesOn = await phone.router().finishQuestionnaire()
    #expect(goesOn)
    #expect(phone.sessionStore.requiresOnboardingQuestionnaire(for: "user-1") == false)
    #expect(phone.client.patches == [OnboardingPatchRequest(funnelStep: "import")])

    let isDone = await phone.router().finishImport()
    #expect(isDone)
    #expect(phone.hasFinishedOnboarding("user-1"))
    #expect(phone.client.patches.last == OnboardingPatchRequest(funnelCompleted: true))
    #expect(phone.client.patches.count == 2)
  }

  @Test("Finishing changes nothing for the next user", arguments: ["user-2", "user-1"])
  func finishingLate(_ next: String) async throws {
    for finish in [SignInRouter.finishQuestionnaire, SignInRouter.finishImport] {
      // The user changes before anything is stored.
      let early = try Phone(serverHas: atPaywall)
      let earlyRouter = early.router()
      early.signOut()
      early.sessionStore.setCurrentUserID(next)
      early.counter.advance()
      let earlyGoesOn = await finish(earlyRouter)()
      #expect(earlyGoesOn == false)
      #expect(early.client.patches.isEmpty)
      #expect(early.sessionStore.hasCompletedInitialStockImport(for: next) == false)
      #expect(early.sessionStore.hasCompletedOnboardingQuestionnaire(for: next) == false)

      // The user changes while the server is being told.
      let late = try Phone(serverHas: atPaywall)
      late.sessionStore.setCurrentUserID("user-1")
      late.client.isHoldingWrites = true
      let router = late.router()
      let work = Task { await finish(router)() }
      await waitUntil { late.client.patches.count == 1 }
      late.signOut()
      late.sessionStore.setCurrentUserID(next)
      late.counter.advance()
      late.client.isHoldingWrites = false
      let lateGoesOn = await work.value
      #expect(lateGoesOn == false)
      #expect(late.onboarding.state == nil)
    }
  }

  @Test("An answer to the last user's guided start does not reach the store")
  func guidedStartAfterReset() async {
    let client = HeldOnboardingClient(finished)
    let store = OnboardingStateStore(client: client)
    store.reset()
    let coordinator = GuidedStartCoordinator.live(store: store, client: client)
    await coordinator.refresh()
    #expect(store.state == finished)

    client.isHoldingReads = true
    let read = Task { await coordinator.refresh() }
    await waitUntil { client.reads == 2 }
    store.reset()
    client.isHoldingReads = false
    await read.value
    #expect(client.reads == 2)
    #expect(store.state == nil)
  }

  @Test("The onboarding store stays empty when an answer arrives after a reset")
  func storeAfterReset() async throws {
    let client = HeldOnboardingClient(finished)
    let store = OnboardingStateStore(client: client)
    client.isHoldingReads = true
    client.isHoldingWrites = true
    let read = Task { await store.refresh() }
    let write = Task { try await store.patch(OnboardingPatchRequest(funnelCompleted: true)) }
    await waitUntil { client.reads == 1 && client.patches.count == 1 }
    store.reset()
    client.isHoldingReads = false
    client.isHoldingWrites = false
    let late = await read.value
    try await write.value
    #expect(client.reads == 1)
    #expect(client.patches.count == 1)
    #expect(late == nil)
    #expect(store.state == nil)

    let fresh = await store.refresh()
    #expect(fresh == finished)
    #expect(store.state == finished)
  }
}
