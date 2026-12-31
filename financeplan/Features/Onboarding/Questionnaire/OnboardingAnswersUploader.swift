import Foundation
import OSLog
import StockPlanShared

extension OnboardingQuestionnaireAnswers {
  /// The answers as the server stores them: enum raw values only, in the
  /// order the questionnaire lists them. Demo picks are not answers and stay
  /// on the device.
  var uploadRequest: OnboardingAnswersRequest {
    OnboardingAnswersRequest(
      goal: goal?.rawValue,
      painPoints: OnboardingPainPoint.allCases.filter(painPoints.contains).map(\.rawValue),
      holdingsPreference: OnboardingHoldingType.allCases.filter(holdings.contains).map(\.rawValue),
      spendingPreference: OnboardingSpendingLeak.allCases.filter(spendingLeaks.contains).map(\.rawValue)
    )
  }
}

/// Sends the questionnaire answers to the server once the account exists.
///
/// The questionnaire runs before sign-in, so its answers live in memory until
/// the account-creation step succeeds. That step also succeeds when the user
/// signs in to an account that already exists (OAuth cannot tell the two
/// apart), so this never sends `replace`: the server keeps whatever an
/// existing account already has, and only a first write is stored.
///
/// It never blocks the flow. `submit` returns at once; the upload runs on its
/// own task, owned here rather than by the questionnaire's view model, which
/// is gone as soon as the flow completes.
@MainActor
final class OnboardingAnswersUploader {
  enum Outcome: Equatable {
    /// The server answered: these are the answers it now holds, which are the
    /// ones sent on a first write and the existing ones otherwise.
    case stored(OnboardingAnswersDTO)
    /// There was nothing to send.
    case nothingToSend
    /// The server will not take this request (4xx, including a backend that
    /// does not have the endpoint yet). Not retried.
    case rejected
    /// Every attempt failed on the network or the server.
    case gaveUp
  }

  /// Waits between attempts: four attempts over about 40 seconds.
  static let defaultRetryDelays: [Duration] = [.seconds(2), .seconds(8), .seconds(30)]

  private let client: any OnboardingAnswersClientProtocol
  private let retryDelays: [Duration]
  private let sleep: @MainActor (Duration) async throws -> Void
  private let onStored: @MainActor () async -> Void
  private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "OnboardingAnswersUploader")
  private var work: Task<Outcome, Never>?

  /// - Parameter onStored: runs after the server has the answers, so the
  ///   onboarding state (and with it the guided-start order) is read again.
  init(
    client: any OnboardingAnswersClientProtocol,
    retryDelays: [Duration] = OnboardingAnswersUploader.defaultRetryDelays,
    sleep: @MainActor @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    onStored: @MainActor @escaping () async -> Void = {}
  ) {
    self.client = client
    self.retryDelays = retryDelays
    self.sleep = sleep
    self.onStored = onStored
  }

  // See GuidedStartCoordinator: a MainActor class released off the main
  // executor aborts on the iOS 26 simulator without this.
  nonisolated deinit {}

  /// Call when the account-creation step reports success. Returns at once.
  func submit(_ answers: OnboardingQuestionnaireAnswers) {
    let request = answers.uploadRequest
    work?.cancel()
    work = Task { [weak self] in
      await self?.upload(request) ?? .gaveUp
    }
  }

  /// Ends the retries, when the session of the user who answered ends: a later
  /// attempt would carry the token of whoever is signed in by then.
  func cancel() {
    work?.cancel()
    work = nil
  }

  /// The upload itself: one attempt, then a retry after each delay while the
  /// failure is one that can pass (no connection, a 5xx).
  func upload(_ request: OnboardingAnswersRequest) async -> Outcome {
    guard !request.isEmpty else { return .nothingToSend }
    var attempt = 0
    while true {
      guard !Task.isCancelled else { return .gaveUp }
      do {
        let stored = try await client.save(request)
        await onStored()
        return .stored(stored)
      } catch {
        if Self.isFinal(error) {
          logger.warning("onboarding answers rejected: \(error.localizedDescription, privacy: .public)")
          return .rejected
        }
        guard attempt < retryDelays.count else {
          logger.warning("onboarding answers upload gave up: \(error.localizedDescription, privacy: .public)")
          return .gaveUp
        }
        do { try await sleep(retryDelays[attempt]) } catch { return .gaveUp }
        attempt += 1
      }
    }
  }

  /// A 4xx will fail the same way next time. 408 and 429 are the exceptions.
  private static func isFinal(_ error: any Error) -> Bool {
    guard let code = (error as? any HTTPClientError)?.statusCode else { return false }
    return (400...499).contains(code) && code != 408 && code != 429
  }

  #if DEBUG
  /// Waits for a `submit` to finish.
  func settle() async -> Outcome? {
    await work?.value
  }
  #endif
}
