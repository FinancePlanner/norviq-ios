import StockPlanShared
import SwiftUI

// The parts of Quick Add and Record Spend that a receipt scan adds. Both forms
// show the same texts, in a `Form` row or in a `FormCard`.

/// "Suggested", until the user changes the pillar.
struct SuggestedPillarCaption: View {
  let basis: String

  var body: some View {
    Text(basis == "history" ? "Suggested from your last spending here" : "Suggested")
      .typography(.caption)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityIdentifier("expense.suggestedPillar")
  }
}

/// The suggested category, in a form that has no list of categories.
struct SuggestedCategoryRow: View {
  let name: String
  let onRemove: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Category")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
        Text(name)
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 8)
      Button("Remove category", systemImage: "xmark", action: onRemove)
        .labelStyle(.iconOnly)
        // In a list row, a plain style would make the whole row the button.
        .buttonStyle(.borderless)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityIdentifier("expense.removeCategory")
    }
  }
}

/// What a receipt's currency means for the amount, below the amount field: the
/// question about the budget's currency, the exchange rate, or a note.
struct ExpenseCurrencyRow: View {
  @Bindable var fields: ExpenseFormFields

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// False when there is nothing to say.
  static func isNeeded(for fields: ExpenseFormFields) -> Bool {
    fields.amountState != .budget || fields.currencyNote != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch fields.amountState {
      case .checking:
        progress("Checking your budget’s currency…")
      case let .question(currency):
        question(currency)
      case let .foreign(currency):
        exchangeRate(currency)
      case .budget:
        if let note = fields.currencyNote { text(for: note) }
      }
    }
    // No color for all of it: that would also color the labels of the buttons.
    .typography(.small)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func progress(_ title: LocalizedStringKey) -> some View {
    HStack(spacing: 8) {
      ProgressView().accessibilityHidden(true)
      Text(title)
    }
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private func text(for note: ExpenseFormFields.CurrencyNote) -> Text {
    switch note {
    case let .receipt(currency):
      Text("This receipt is in \(currency).")
    case let .enterAmount(receipt, budget):
      Text("This receipt is in \(receipt). Enter the amount in \(budget).")
    case let .unchecked(currency?):
      Text("This receipt is in \(currency). We couldn’t check your budget’s currency, so enter the amount yourself.")
    case .unchecked(nil):
      Text("We couldn’t check your budget’s currency, so enter the amount yourself.")
    }
  }

  // MARK: - "Is your budget in EUR?"

  @ViewBuilder
  private func question(_ currency: String) -> some View {
    Text("This receipt is in \(currency).")
    VStack(alignment: .leading, spacing: 2) {
      Text("Is your budget in \(currency)?").typography(.small, weight: .semibold)
      Text("Your budget amounts stay the same.").foregroundStyle(AppTheme.Colors.secondaryText)
    }
    if fields.didAnswerFail {
      Text("Couldn’t change your budget’s currency. Try again.").foregroundStyle(AppTheme.Colors.danger)
    }
    HStack(spacing: 12) {
      answer("Yes", identifier: "expense.budgetCurrency.yes") { await fields.confirmBudgetCurrency() }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(AppTheme.Colors.onTint)
      answer("No", identifier: "expense.budgetCurrency.no") { await fields.declineBudgetCurrency() }
        .buttonStyle(.bordered)
      if fields.isAnswering { ProgressView() }
    }
    .disabled(fields.isAnswering)
  }

  private func answer(
    _ title: LocalizedStringKey, identifier: String, action: @escaping @MainActor () async -> Void
  ) -> some View {
    // Not tied to the view: a change that was sent has to be finished.
    Button { Task { await action() } } label: {
      Text(title).frame(minWidth: 44, minHeight: 30)
    }
    .accessibilityIdentifier(identifier)
  }

  // MARK: - Exchange rate

  @ViewBuilder
  private func exchangeRate(_ currency: String) -> some View {
    if MoneyFormatter.resolvedCode(fields.receiptMetadata?.currency) == currency {
      Text("This receipt is in \(currency).")
    }
    // The label names both currencies, so that the rate is not entered upside down.
    let label = fields.budgetCurrency.map { Text("1 \(currency) in \($0)") } ?? Text("1 \(currency) in your budget’s currency")
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(spacing: 12))
    layout {
      label.accessibilityHidden(true)
      TextField("Exchange rate", text: $fields.exchangeRateText)
        .keyboardType(.decimalPad)
        .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        .frame(minHeight: 44)
        .accessibilityLabel(label)
        .accessibilityIdentifier("expense.exchangeRate")
    }
    if let saved = fields.savedAmount {
      Text("Will be saved as \(MoneyFormatter.string(saved.amount, currencyCode: fields.budgetCurrency)).")
        .foregroundStyle(AppTheme.Colors.secondaryText)
    }
    Button(action: fields.enterAmountInBudgetCurrency) {
      (fields.budgetCurrency.map { Text("Enter the amount in \($0) instead") }
        ?? Text("Enter the amount in your budget’s currency instead"))
        .multilineTextAlignment(.leading)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
    // In a list row, a plain style would make the whole row the button.
    .buttonStyle(.borderless)
    .accessibilityIdentifier("expense.enterBudgetCurrency")
  }
}
