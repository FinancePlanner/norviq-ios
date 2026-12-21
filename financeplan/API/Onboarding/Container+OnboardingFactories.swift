import Factory
import Foundation

extension Container {
  var onboardingClient: Factory<any OnboardingClientProtocol> {
    self { @MainActor [unowned self] in
      let env = self.appEnvironment()
      let auth = self.authSessionManager()
      return OnboardingHTTPClient(
        baseURL: env.current.apiBaseUrl,
        authTokenProvider: { try? await auth.validAccessToken() }
      )
    }
  }

  var onboardingAnswersClient: Factory<any OnboardingAnswersClientProtocol> {
    self { @MainActor [unowned self] in
      let env = self.appEnvironment()
      let auth = self.authSessionManager()
      return OnboardingAnswersHTTPClient(
        baseURL: env.current.apiBaseUrl,
        authTokenProvider: { try? await auth.validAccessToken() }
      )
    }
  }

  /// A singleton: the upload outlives the questionnaire flow that starts it.
  var onboardingAnswersUploader: Factory<OnboardingAnswersUploader> {
    self { @MainActor [unowned self] in
      let store = self.onboardingStateStore()
      return OnboardingAnswersUploader(
        client: self.onboardingAnswersClient(),
        onStored: { await store.refresh() }
      )
    }.singleton
  }

  var onboardingStateStore: Factory<OnboardingStateStore> {
    self { @MainActor [unowned self] in OnboardingStateStore(client: self.onboardingClient()) }.singleton
  }
}
