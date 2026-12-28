import Factory
import Foundation

extension Container {
  var receiptsHTTPClient: Factory<ReceiptsHTTPClient> {
    self { @MainActor [unowned self] in
      let env = self.appEnvironment()
      let auth = self.authSessionManager()
      return ReceiptsHTTPClient(
        baseURL: env.current.apiBaseUrl,
        session: URLSession.shared,
        authTokenProvider: { try? await auth.validAccessToken() }
      )
    }
  }
}
