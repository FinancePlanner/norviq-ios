import Factory
import Foundation

extension Container {
  var dipsService: Factory<any DipsServicing> {
    self { @MainActor in
      DefaultDipsService(environmentManager: self.appEnvironment())
    }
  }
}
