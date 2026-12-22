import Combine
import PostHog
import SwiftUI

@MainActor
final class OnboardingImportViewModel: ObservableObject {
  nonisolated deinit {}

  enum CompletedFlow {
    case stocks
    case expenses
    case crypto
  }

  enum OptionalNextAction {
    case setUpExpenses
    case setUpStocks

    var title: String {
      switch self {
      case .setUpExpenses:
        return "Set up expenses next"
      case .setUpStocks:
        return "Set up stocks next"
      }
    }
  }

  enum Step: Hashable {
    case mainMenu
    case chooseStockMethod
    case manual
    case crypto
    case expenseBudgetSetup
    case success
    case done
  }

  @Published var step: Step = .mainMenu
  private var hasCompletedStocksSetup = false
  private var hasCompletedExpensesSetup = false
  private var hasCompletedCryptoSetup = false

  func startStockImport() {
    step = .chooseStockMethod
  }

  func startCryptoImport() {
    step = .crypto
  }

  func startExpenseImport() {
    step = .expenseBudgetSetup
  }

  func selectStockMethod(_ method: StockImportMethod) {
    switch method {
    case .broker:
      // The import itself ran in a sheet over the method screen.
      finish(completedFlow: .stocks)
    case .manual:
      step = .manual
    }
  }

  func backToMain() { step = .mainMenu }
  func backToChooseStock() { step = .chooseStockMethod }
  func finish(completedFlow: CompletedFlow) {
    switch completedFlow {
    case .stocks:
      hasCompletedStocksSetup = true
    case .expenses:
      hasCompletedExpensesSetup = true
    case .crypto:
      hasCompletedCryptoSetup = true
    }
    step = .success
  }

  var optionalNextAction: OptionalNextAction? {
    if hasCompletedStocksSetup && !hasCompletedExpensesSetup {
      return .setUpExpenses
    }
    if hasCompletedExpensesSetup && !hasCompletedStocksSetup {
      return .setUpStocks
    }
    return nil
  }

  func startOptionalNextAction() {
    switch optionalNextAction {
    case .setUpExpenses:
      step = .expenseBudgetSetup
    case .setUpStocks:
      step = .chooseStockMethod
    case .none:
      break
    }
  }

  func complete() {
    // PostHog: Track onboarding completion
    PostHogSDK.shared.capture("onboarding_completed", properties: [
      "completed_stocks": hasCompletedStocksSetup,
      "completed_expenses": hasCompletedExpensesSetup,
      "completed_crypto": hasCompletedCryptoSetup,
    ])
    step = .done
  }
}
