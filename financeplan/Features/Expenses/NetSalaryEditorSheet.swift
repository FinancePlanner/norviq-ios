import SwiftUI

/// "Adjust monthly budget": a month's income and the currency its budget is in.
/// It closes only once the save has succeeded.
struct NetSalaryEditorSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var editor: MonthlyBudgetEditor
  @FocusState private var isValueFocused: Bool
  @State private var successFeedbackTrigger = 0
  @State private var problemFeedbackTrigger = 0

  init(month: Date, store: any MonthlyBudgetStore) {
    _editor = State(initialValue: MonthlyBudgetEditor(month: month, store: store))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Monthly Budget") {
          Text(editor.month.formatted(.dateTime.month(.wide).year()))
            .foregroundStyle(.secondary)

          amountRow

          if editor.problem == .unreadableAmount, let message = editor.problem?.message {
            Text(message)
              .font(.footnote)
              .foregroundStyle(AppTheme.Colors.danger)
              .accessibilityIdentifier("expenses.salaryValidationMessage")
          }

          Text("You can include take-home salary and extra monthly income sources.")
            .font(.footnote)
            .foregroundStyle(.secondary)

          BudgetCurrencyRows(editor: editor)
        }
        .disabled(editor.isSaving)
      }
      .listStyle(.insetGrouped)
      // In sight wherever the form is scrolled to.
      .safeAreaInset(edge: .bottom) {
        if let problem = editor.problem, problem != .unreadableAmount { BudgetProblemBanner(problem: problem) }
      }
      .navigationTitle("Adjust Monthly Budget")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
            .disabled(editor.isSaving)
        }

        ToolbarItem(placement: .confirmationAction) {
          // Not tied to the view: a save that was sent has to be finished.
          Button { Task { await editor.save() } } label: {
            HStack(spacing: 6) {
              Text("Save")
              if editor.isSaving { ProgressView() }
            }
          }
          .disabled(!editor.canSave)
          .accessibilityIdentifier("expenses.salarySaveButton")
        }
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") { isValueFocused = false }
        }
      }
    }
    // Closed now, it could not say that the save failed.
    .interactiveDismissDisabled(editor.isSaving)
    .task { await editor.load() }
    .onChange(of: editor.isSaved) {
      successFeedbackTrigger += 1
      dismiss()
    }
    .onChange(of: editor.didLoadFail) { _, didFail in
      if didFail { AccessibilityNotification.Announcement(String(localized: "Couldn’t load your budget’s currency.")).post() }
    }
    .onChange(of: editor.problem) { _, problem in
      guard let problem else { return }
      problemFeedbackTrigger += 1
      if problem == .unreadableAmount { AccessibilityNotification.Announcement(problem.message).post() }
    }
    .appSensoryFeedback(success: successFeedbackTrigger, destructive: problemFeedbackTrigger)
    .animation(.easeOut(duration: 0.2), value: editor.problem)
  }

  private var amountRow: some View {
    HStack(spacing: 4) {
      if let symbol = MoneyFormatter.symbol(for: editor.currency) {
        Text(symbol)
          .foregroundStyle(.secondary)
      }
      TextField("Monthly budget", text: $editor.amountText)
        .keyboardType(.decimalPad)
        .focused($isValueFocused)
        .accessibilityIdentifier("expenses.salaryAmountField")
    }
  }
}

/// Why a budget was not saved, at the bottom of its sheet. VoiceOver reads it at once.
struct BudgetProblemBanner: View {
  let problem: MonthlyBudgetEditor.Problem

  var body: some View {
    // Any larger and it covers the fields that it asks to check.
    FormErrorBanner(message: problem.message, maximumTextSize: .accessibility1)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 20)
      .padding(.bottom, 8)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("expenses.salaryError")
      .onChange(of: problem, initial: true) { AccessibilityNotification.Announcement(problem.message).post() }
  }
}

/// A view of its own, so that typing an amount does not build the list again.
private struct BudgetCurrencyRows: View {
  @Bindable var editor: MonthlyBudgetEditor

  var body: some View {
    if editor.isLoaded {
      Picker("Currency", selection: $editor.currency) {
        ForEach(editor.currencyOptions) { option in
          Text(verbatim: option.name).tag(option.code)
        }
      }
      .pickerStyle(.navigationLink)
      .accessibilityIdentifier("expenses.salaryCurrencyPicker")
      .onChange(of: editor.isCurrencyChanged) { _, isChanged in
        if isChanged { announceNote() }
      }

      if editor.isCurrencyChanged {
        Text(note)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("expenses.salaryCurrencyNote")
      }
    } else if editor.didLoadFail {
      Text("Couldn’t load your budget’s currency.")
        .foregroundStyle(AppTheme.Colors.danger)
      Button("Try again") { Task { await editor.load() } }
        .accessibilityIdentifier("expenses.salaryCurrencyRetry")
    } else {
      HStack(spacing: 8) {
        ProgressView().accessibilityHidden(true)
        Text("Checking your budget’s currency…")
      }
      .accessibilityElement(children: .combine)
    }
  }

  private var note: String {
    String(localized: "Amounts stay as they are and are not converted. This also applies to this month’s expenses.")
  }

  /// The list closes at the same moment, and would cut off anything less urgent.
  private func announceNote() {
    var announcement = AttributedString(note)
    announcement.accessibilitySpeechAnnouncementPriority = .high
    AccessibilityNotification.Announcement(announcement).post()
  }
}
