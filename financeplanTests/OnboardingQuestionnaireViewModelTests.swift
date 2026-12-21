import XCTest
@testable import financeplan

@MainActor
final class OnboardingQuestionnaireViewModelTests: XCTestCase {

  // MARK: - Step machine

  func testInitialStepIsWelcome() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    XCTAssertEqual(viewModel.step, .welcome)
  }

  func testAdvanceMovesToNextStep() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.advance()
    XCTAssertEqual(viewModel.step, .goal)
  }

  func testAdvanceStopsAtFinalStep() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .paywall)
    viewModel.advance()
    XCTAssertEqual(viewModel.step, .paywall, "advance must clamp at final step")
  }

  func testGoBackMovesToPreviousStep() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .painPoints)
    viewModel.goBack()
    XCTAssertEqual(viewModel.step, .goal)
  }

  func testGoBackFromWelcomeIsNoop() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.goBack()
    XCTAssertEqual(viewModel.step, .welcome)
  }

  // MARK: - Progress bar visibility

  func testProgressBarHiddenOnWelcome() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    XCTAssertFalse(viewModel.progressBarVisible)
  }

  func testProgressBarHiddenOnAccountCreation() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .accountCreation)
    XCTAssertFalse(viewModel.progressBarVisible)
  }

  func testProgressBarHiddenOnPaywall() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .paywall)
    XCTAssertFalse(viewModel.progressBarVisible)
  }

  func testProgressBarVisibleOnGoal() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .goal)
    XCTAssertTrue(viewModel.progressBarVisible)
  }

  func testProgressFractionAdvances() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .goal)
    let firstFraction = viewModel.progressFraction
    viewModel.transition(to: .painPoints)
    XCTAssertGreaterThan(viewModel.progressFraction, firstFraction)
  }

  // MARK: - Answer mutators

  func testSetGoalUpdatesAnswers() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.setGoal(.trackEverything)
    XCTAssertEqual(viewModel.answers.goal, .trackEverything)
  }

  func testTogglePainPointAddsThenRemoves() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.togglePainPoint(.scattered)
    XCTAssertTrue(viewModel.answers.painPoints.contains(.scattered))
    viewModel.togglePainPoint(.scattered)
    XCTAssertFalse(viewModel.answers.painPoints.contains(.scattered))
  }

  func testRecordDemoPickIsIdempotent() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.recordDemoPick("AAPL")
    viewModel.recordDemoPick("AAPL")
    viewModel.recordDemoPick("MSFT")
    XCTAssertEqual(viewModel.answers.demoPicks, ["AAPL", "MSFT"])
  }

  func testFallbackSeedsThreeDefaults() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.recordDemoPick("NVDA")
    viewModel.resetDemoPicksAndSeedFallback()
    XCTAssertEqual(viewModel.answers.demoPicks, OnboardingDemoTickers.fallbackPicks)
  }

  // MARK: - Demo allocation (no prices, no outcomes)

  func testDemoAllocationWeightIsEqualSplit() async {
    await Task.yield()
    XCTAssertEqual(OnboardingDemoAllocation.weightLabel(count: 3), "33.3%")
    XCTAssertEqual(OnboardingDemoAllocation.weightLabel(count: 2), "50.0%")
    XCTAssertEqual(OnboardingDemoAllocation.weightLabel(count: 0), "0%")
  }

  func testShareTextListsPicksAndWeightsOnly() async {
    await Task.yield()
    let text = OnboardingDemoAllocation.shareText(symbols: ["VTI", "AAPL", "MSFT"])
    XCTAssertEqual(text, "My Norviq starter plan: VTI 33.3%, AAPL 33.3%, MSFT 33.3%.")
    XCTAssertFalse(text.contains("$"), "share text must not carry a dollar figure")
    XCTAssertFalse(text.contains("years"), "share text must not project an outcome")
  }

  // MARK: - Step list (trimmed questionnaire)

  func testStepOrderIsTheTrimmedFlow() async {
    await Task.yield()
    XCTAssertEqual(
      OnboardingQuestionnaireViewModel.Step.allCases.map(\.analyticsName),
      [
        "welcome", "goal", "pain_points", "holdings_preference", "spending_preference",
        "demo_build", "value_reveal", "account_creation", "paywall"
      ]
    )
  }

  func testAdvanceWalksEveryStepInOrder() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    var visited = [viewModel.step]
    for _ in 0..<OnboardingQuestionnaireViewModel.Step.allCases.count {
      viewModel.advance()
      if visited.last != viewModel.step { visited.append(viewModel.step) }
    }
    XCTAssertEqual(visited, OnboardingQuestionnaireViewModel.Step.allCases)
  }

  func testPainPointsAdvancesStraightToHoldings() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .painPoints)
    viewModel.advance()
    XCTAssertEqual(viewModel.step, .holdingsPreference)
  }

  func testSpendingAdvancesStraightToDemoBuild() async {
    await Task.yield()
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .spendingPreference)
    viewModel.advance()
    XCTAssertEqual(viewModel.step, .demoBuild)
  }

  func testProgressBarCoversTheSixQuestionSteps() async {
    await Task.yield()
    XCTAssertEqual(
      OnboardingQuestionnaireViewModel.progressBarSteps,
      [.goal, .painPoints, .holdingsPreference, .spendingPreference, .demoBuild, .valueReveal]
    )
    let viewModel = OnboardingQuestionnaireViewModel()
    viewModel.transition(to: .valueReveal)
    XCTAssertEqual(viewModel.progressFraction, 1.0, accuracy: 0.0001)
  }

  func testOptionTitlesCarryNoEmojiOrEmDash() async {
    await Task.yield()
    let titles = OnboardingGoal.allCases.map(\.title)
      + OnboardingPainPoint.allCases.map(\.title)
      + OnboardingHoldingType.allCases.map(\.title)
      + OnboardingSpendingLeak.allCases.map(\.title)
    for title in titles {
      XCTAssertFalse(title.contains("\u{2014}"), "em dash in \(title)")
      XCTAssertFalse(title.contains("!"), "exclamation mark in \(title)")
      XCTAssertFalse(
        title.unicodeScalars.contains { $0.properties.isEmojiPresentation },
        "emoji in \(title)"
      )
    }
  }

  // MARK: - Inline phrase builder (Screen 11 dynamic copy)

  func testInlinePhraseEmptyWhenNoSelections() async {
    await Task.yield()
    let answers = OnboardingQuestionnaireAnswers()
    XCTAssertEqual(answers.spendingLeaksInlinePhrase, "")
  }

  func testInlinePhraseSingleSelection() async {
    await Task.yield()
    var answers = OnboardingQuestionnaireAnswers()
    answers.spendingLeaks = [.dining]
    XCTAssertEqual(answers.spendingLeaksInlinePhrase, "dining")
  }

  func testInlinePhraseTwoSelectionsUsesAnd() async {
    await Task.yield()
    var answers = OnboardingQuestionnaireAnswers()
    answers.spendingLeaks = [.dining, .subscriptions]
    let phrase = answers.spendingLeaksInlinePhrase
    XCTAssertTrue(phrase.contains("dining"))
    XCTAssertTrue(phrase.contains("subscriptions"))
    XCTAssertTrue(phrase.contains(" and "))
    XCTAssertFalse(phrase.contains(", "))
  }

  func testInlinePhraseThreeSelectionsUsesCommasAndAnd() async {
    await Task.yield()
    var answers = OnboardingQuestionnaireAnswers()
    answers.spendingLeaks = [.dining, .subscriptions, .travel]
    let phrase = answers.spendingLeaksInlinePhrase
    XCTAssertTrue(phrase.contains(", "), "three+ items must use comma separator")
    XCTAssertTrue(phrase.contains(" and "), "last item must be joined with 'and'")
  }

  // MARK: - Demo ticker ordering

  func testDemoTickerOrderingPrioritisesETFsWhenIndexFundsPicked() async {
    await Task.yield()
    let ordered = OnboardingDemoTickers.ordered(forHoldings: [.indexFunds])
    let firstSymbol = ordered.first?.symbol ?? ""
    XCTAssertTrue(
      ["VTI", "VOO"].contains(firstSymbol),
      "ETFs must surface first when index funds preferred — got \(firstSymbol)"
    )
  }

  func testDemoTickerOrderingFallsBackToCanonicalOrderWhenNoHint() async {
    await Task.yield()
    let ordered = OnboardingDemoTickers.ordered(forHoldings: [])
    XCTAssertEqual(ordered.map(\.symbol), OnboardingDemoTickers.all.map(\.symbol))
  }

  func testFallbackPicksContainsThreeTickers() async {
    await Task.yield()
    XCTAssertEqual(OnboardingDemoTickers.fallbackPicks.count, 3)
  }
}
