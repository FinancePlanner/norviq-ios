import StockPlanShared
import SwiftUI

struct HomeQuickExpenseDraft: Equatable {
  let title: String
  let amount: Double
  let pillar: BudgetPillar
  let occurredOn: Date
  let splitMode: ExpenseSplitMode
  let userSharePercent: Double
  /// Receipt provenance (VAT, merchant tax id, source) captured when the entry
  /// was seeded from a scanned receipt. Nil for manually typed spend.
  var receiptMetadata: ExpenseReceiptMetadata?
  var categoryId: String?
  /// What was paid in another currency. `amount` is in the budget's.
  var foreignAmount: Double?
  var foreignCurrency: String?
  var exchangeRate: Double?
  var notes: String?
}

struct HomeQuickExpenseSheet: View {
  let onSave: @MainActor (HomeQuickExpenseDraft) async -> String?
  private let defaultSharePercent: Double

  @Environment(\.dismiss) private var dismiss
  @State private var fields: ExpenseFormFields
  @State private var splitMode: ExpenseSplitMode = .personal
  @State private var userSharePercent: Double
  @State private var isSaving = false
  @State private var errorMessage: String?
  @State private var page: SpendSheetPage

  /// `defaultSharePercent` is the household's for a new shared expense; 100
  /// when none is set.
  init(
    budget: any ReceiptBudgetProviding,
    defaultSharePercent: Double = 100,
    startsScanning: Bool = false,
    onSave: @escaping @MainActor (HomeQuickExpenseDraft) async -> String?
  ) {
    self.onSave = onSave
    self.defaultSharePercent = defaultSharePercent
    _fields = State(initialValue: ExpenseFormFields(budget: budget))
    _userSharePercent = State(initialValue: defaultSharePercent)
    _page = State(initialValue: SpendSheetPage(startsScanning: startsScanning))
  }

  private var canSave: Bool {
    !fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (fields.savedAmount?.amount ?? 0) > 0
      && !isSaving
  }

  var body: some View {
    Group {
      if page.isScanning {
        ReceiptScannerView(onScan: fill, onCancel: cancelScan, onEnterManually: { page.showForm() })
      } else {
        form
      }
    }
    // Starts again after the form and the scanner have changed places.
    .task(id: fields.budgetCheckID) { await fields.checkBudget() }
    // Opened by Siri, the sheet can be up before the household's share has loaded.
    .onChange(of: defaultSharePercent) { old, new in
      if userSharePercent == old { userSharePercent = new }
    }
  }

  private var form: some View {
    NavigationStack {
      Form {
        Section {
          Button {
            page.showScanner()
          } label: {
            Label("Scan receipt", systemImage: "doc.text.viewfinder")
          }
          .disabled(isSaving)
          .accessibilityIdentifier("quickExpense.scanReceipt")
        }

        Section("Record Spend") {
          TextField("Title", text: $fields.title)
            .textInputAutocapitalization(.words)

          HStack(spacing: 8) {
            if let symbol = MoneyFormatter.symbol(for: fields.amountCurrency) {
              Text(symbol).foregroundStyle(.secondary)
            }
            TextField("Amount", text: $fields.amountText)
              .keyboardType(.decimalPad)
              .disabled(fields.isAmountLocked)
          }

          if ExpenseCurrencyRow.isNeeded(for: fields) {
            ExpenseCurrencyRow(fields: fields)
          }

          DatePicker("Date", selection: $fields.occurredOn, displayedComponents: .date)

          Picker("Pillar", selection: $fields.pillar) {
            ForEach(BudgetPillar.allCases, id: \.self) { entry in
              Text(entry.title).tag(entry)
            }
          }

          if let basis = fields.suggestionBasis {
            SuggestedPillarCaption(basis: basis)
          }

          if let category = fields.categoryName {
            SuggestedCategoryRow(name: category) { fields.categoryId = nil }
          }

          Picker("Split Mode", selection: $splitMode) {
            ForEach(ExpenseSplitMode.allCases, id: \.self) { mode in
              Text(mode == .personal ? "Personal" : "Shared").tag(mode)
            }
          }

          if splitMode == .shared {
            HStack {
              Text("Your Share")
              Spacer()
              Text("\(Int(userSharePercent.rounded()))%")
                .foregroundStyle(.secondary)
            }
            Slider(value: $userSharePercent, in: 0...100, step: 1)
          }
        }

        Section("Notes") {
          TextField("Optional notes", text: $fields.notes, axis: .vertical)
            .lineLimit(2...5)
            .accessibilityIdentifier("quickExpense.notes")
        }
      }
      // Above the keyboard, which would hide a row at the end of the form.
      .safeAreaInset(edge: .bottom) {
        if let errorMessage {
          FormErrorBanner(message: errorMessage)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
      }
      .navigationTitle("Quick Add")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          // As text, it leaves too little room for the title at large text sizes.
          Button("Cancel", systemImage: "xmark") { dismiss() }
            .labelStyle(.iconOnly)
            .disabled(isSaving)
        }

        ToolbarItem(placement: .confirmationAction) {
          if #available(iOS 26, *) {
            Button {
              Task { await submit() }
            } label: {
              if isSaving {
                ProgressView()
              } else {
                Text("Save")
              }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSave)
          } else {
            Button {
              Task { await submit() }
            } label: {
              if isSaving {
                ProgressView()
              } else {
                Text("Save")
              }
            }
            .disabled(!canSave)
          }
        }
      }
    }
  }

  private func cancelScan() {
    if !page.cancelScan() { dismiss() }
  }

  private func fill(from scan: ReceiptScan) {
    page.showForm()
    errorMessage = nil
    Task {
      // This form has no list of the user's own pillars, nor of categories.
      await fields.fill(from: scan, pillars: BudgetPillar.allCases, categories: nil)
    }
  }

  private func submit() async {
    guard let saved = fields.savedAmount, saved.amount > 0 else {
      errorMessage = String(localized: "Enter a valid amount.")
      return
    }

    let title = fields.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else {
      errorMessage = String(localized: "Spend entry needs a title.")
      return
    }

    errorMessage = nil
    isSaving = true
    defer { isSaving = false }

    let draft = HomeQuickExpenseDraft(
      title: title,
      amount: saved.amount,
      pillar: fields.pillar,
      occurredOn: fields.occurredOn,
      splitMode: splitMode,
      userSharePercent: splitMode == .shared ? userSharePercent : 100,
      receiptMetadata: fields.receiptMetadata,
      categoryId: fields.categoryId,
      foreignAmount: saved.foreignAmount,
      foreignCurrency: saved.foreignCurrency,
      exchangeRate: saved.exchangeRate,
      notes: RecordSpendSheet.draftNotes(fields.notes, isEditing: false)
    )
    if let saveError = await onSave(draft) {
      errorMessage = saveError
      return
    }
    dismiss()
  }
}
