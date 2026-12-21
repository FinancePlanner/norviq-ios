import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@MainActor
@Suite("Guided start ordering")
struct GuidedStartOrderingTests {
  private func state(order: [String]?, holding: Bool = false, budget: Bool = false, goal: Bool = false) -> OnboardingStateDTO {
    OnboardingStateDTO(
      funnelCompletedAt: Date(),
      addHoldingCompleted: holding,
      setBudgetCompleted: budget,
      setGoalCompleted: goal,
      guidedStartOrder: order
    )
  }

  @Test("With no order from the server, today's order stays")
  func defaultOrder() {
    #expect(GuidedStartStep.ordered(by: nil) == [.addHolding, .setBudget, .setGoal])
    #expect(GuidedStartStep.ordered(by: []) == [.addHolding, .setBudget, .setGoal])
    #expect(GuidedStartProgress(nil).steps == [.addHolding, .setBudget, .setGoal])
    #expect(GuidedStartProgress(state(order: nil)).steps == [.addHolding, .setBudget, .setGoal])
    #expect(GuidedStartProgress(state(order: nil)).next == .addHolding)
  }

  @Test("The server's order is the order shown")
  func serverOrder() {
    // A "where my money goes" goal: the budget first.
    let budgetFirst = GuidedStartProgress(state(order: ["set_budget", "add_holding", "set_goal"]))
    #expect(budgetFirst.steps == [.setBudget, .addHolding, .setGoal])
    #expect(budgetFirst.next == .setBudget)

    // A long-term goal: the goal first.
    let goalFirst = GuidedStartProgress(state(order: ["set_goal", "add_holding", "set_budget"]))
    #expect(goalFirst.steps == [.setGoal, .addHolding, .setBudget])
    #expect(goalFirst.next == .setGoal)

    // A portfolio goal keeps the holding first.
    let holdingFirst = GuidedStartProgress(state(order: ["add_holding", "set_budget", "set_goal"]))
    #expect(holdingFirst.steps == [.addHolding, .setBudget, .setGoal])
  }

  @Test("next is the first step in that order that is not done")
  func nextFollowsOrder() {
    let order = ["set_budget", "set_goal", "add_holding"]
    #expect(GuidedStartProgress(state(order: order, budget: true)).next == .setGoal)
    #expect(GuidedStartProgress(state(order: order, budget: true, goal: true)).next == .addHolding)
    #expect(GuidedStartProgress(state(order: order, holding: true)).next == .setBudget)

    let done = GuidedStartProgress(state(order: order, holding: true, budget: true, goal: true))
    #expect(done.isAllDone)
    #expect(done.completedCount == 3)
  }

  @Test("Unknown ids and repeats are dropped, and a missing step is appended")
  func tolerantOfBadOrders() {
    #expect(GuidedStartStep.ordered(by: ["set_goal", "connect_bank", "set_goal"]) == [.setGoal, .addHolding, .setBudget])
    #expect(GuidedStartStep.ordered(by: ["nonsense"]) == [.addHolding, .setBudget, .setGoal])
    #expect(GuidedStartStep.ordered(by: ["set_budget"]) == [.setBudget, .addHolding, .setGoal])
  }

  @Test("An onboarding state without guidedStartOrder still decodes")
  func decodesWithoutOrder() throws {
    let old = #"{"addHoldingCompleted":false,"setBudgetCompleted":true,"setGoalCompleted":false}"#
    let decoded = try JSONDecoder.stockPlanShared.decode(OnboardingStateDTO.self, from: Data(old.utf8))
    #expect(decoded.guidedStartOrder == nil)
    #expect(GuidedStartProgress(decoded).next == .addHolding)

    let new = #"{"addHoldingCompleted":false,"setBudgetCompleted":true,"setGoalCompleted":false,"guidedStartOrder":["set_budget","set_goal","add_holding"]}"#
    let ordered = try JSONDecoder.stockPlanShared.decode(OnboardingStateDTO.self, from: Data(new.utf8))
    #expect(ordered.guidedStartOrder == ["set_budget", "set_goal", "add_holding"])
    #expect(GuidedStartProgress(ordered).next == .setGoal)
  }
}
