import Factory
import Foundation

extension Container {
  var cadenceService: Factory<any CadenceServicing> {
    self { @MainActor in
      DefaultCadenceService(environmentManager: self.appEnvironment())
    }
  }

  var cadenceShareService: Factory<any CadenceShareServicing> {
    self { @MainActor in
      DefaultCadenceShareService(
        environmentManager: self.appEnvironment(),
        authSessionManager: self.authSessionManager()
      )
    }
  }

  /// Shared so the stock tab, the zones list and the entry points agree on
  /// whether Cadence is on for this account. Reset on sign-out.
  var cadenceStore: Factory<CadenceStore> {
    self { @MainActor in CadenceStore() }.singleton
  }
}
