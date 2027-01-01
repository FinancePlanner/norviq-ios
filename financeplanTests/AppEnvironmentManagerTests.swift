import XCTest
@testable import financeplan

@MainActor
final class AppEnvironmentManagerTests: XCTestCase {
  // Unique per instance. A fixed suite name is shared process-wide, so these
  // tests raced any other suite touching the same domain once the whole bundle
  // started running together.
  private let defaultsSuiteName = "AppEnvironmentManagerTests.\(UUID().uuidString)"
  private var defaults: UserDefaults!

  override func setUp() async throws {
    // UserDefaults(suiteName:) is failable, and `defaults` is implicitly
    // unwrapped — a nil here raised SIGABRT and took the whole test host down
    // with it, reporting every later test in the run as a 0.000s crash rather
    // than pointing at this line. XCTUnwrap keeps it a single test failure.
    defaults = try XCTUnwrap(
      UserDefaults(suiteName: defaultsSuiteName),
      "Could not open UserDefaults suite \(defaultsSuiteName)"
    )
    defaults.removePersistentDomain(forName: defaultsSuiteName)
  }

  override func tearDown() async throws {
    defaults?.removePersistentDomain(forName: defaultsSuiteName)
    defaults = nil
  }

  func testLegacyDevBuildSettingFallsBackToProductionForArchives() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: ["NorviqAPIEnvironment": "dev"],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
    XCTAssertNil(manager.schemeEnvironment)
  }

  func testBuildSettingForcesProductionEnvironmentForAppStoreRelease() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: ["NorviqAPIEnvironment": "production"],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
    XCTAssertEqual(manager.schemeEnvironment, AppEnvironments.production)
  }

  func testPersistedEnvironmentDoesNotOverrideForcedBuildEnvironment() async {
    await Task.yield()
    defaults.set(AppEnvironments.production.title, forKey: "environment")

    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: ["NorviqAPIEnvironment": "production"],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
  }

  func testPersistedEnvironmentOnlyAppliesToDebugBuilds() async {
    await Task.yield()
    defaults.set("dev", forKey: "environment")

    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: [:],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false,
      isTestFlight: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
  }

  func testDebugBuildDefaultsToLocal() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: [:],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: true,
      isTestFlight: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.local)
  }

  func testTestFlightDefaultsToProduction() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: [:],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false,
      isTestFlight: true
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
  }

  /// The scheme's launch settings reach the tests too, and they name production.
  func testUnitTestsNeverUseProduction() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [
        "XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration",
        "NORVIQ_ENVIRONMENT": "production"
      ],
      arguments: [],
      infoDictionary: ["NorviqAPIEnvironment": "production"],
      defaults: defaults,
      schemeEnvironmentValue: "production",
      isDebugBuild: true
    )

    XCTAssertEqual(manager.current, AppEnvironments.local)
  }

  func testThisTestRunDoesNotUseProduction() async {
    await Task.yield()
    XCTAssertEqual(AppEnvironmentManager().current, AppEnvironments.local)
  }

  func testUITestsUseLocalUnlessTheyNameAServer() async {
    await Task.yield()
    func environment(_ variables: [String: String]) -> AppEnvironment {
      AppEnvironmentManager(
        environmentVariables: variables,
        arguments: ["financeplan", "-ui_test_skip_splash"],
        infoDictionary: ["NorviqAPIEnvironment": "production"],
        defaults: defaults,
        schemeEnvironmentValue: nil,
        isDebugBuild: true
      ).current
    }

    XCTAssertEqual(environment([:]), AppEnvironments.local)
    XCTAssertEqual(environment(["NORVIQ_ENVIRONMENT": "production"]), AppEnvironments.production)
  }

  func testTestSettingsCannotMoveAReleaseBuild() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"],
      arguments: ["financeplan", "-ui_test_skip_splash"],
      infoDictionary: ["NorviqAPIEnvironment": "production"],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: false
    )

    XCTAssertEqual(manager.current, AppEnvironments.production)
  }

  func testAllowedEnvironmentsReturnsAllCasesWhenLocal() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: [:],
      infoDictionary: [:],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: true,
      isTestFlight: false
    )
    XCTAssertEqual(manager.allowedEnvironmentsWhen(isLoggedIn: false), AppEnvironments.allCases)
  }

  func testAllowedEnvironmentsReturnsEmptyWhenProduction() async {
    await Task.yield()
    let manager = AppEnvironmentManager(
      environmentVariables: ["NORVIQ_ENVIRONMENT": "production"],
      infoDictionary: [:],
      defaults: defaults,
      schemeEnvironmentValue: nil,
      isDebugBuild: true,
      isTestFlight: false
    )
    XCTAssertTrue(manager.allowedEnvironmentsWhen(isLoggedIn: false).isEmpty)
  }
}
