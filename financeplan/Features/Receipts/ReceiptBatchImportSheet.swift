import PhotosUI
import StockPlanShared
import SwiftUI

/// Turns photographed receipts into expenses.
///
/// Photograph or pick up to five receipts, check what was read, then add.
/// Everything is editable and every line has a toggle: OCR is a guess and
/// these become the month's spending, so nothing is written until the user
/// confirms it.
@MainActor
struct ReceiptBatchImportSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var viewModel: ReceiptBatchImportViewModel
  @State private var isCameraPresented = false

  let onImportCompleted: @MainActor () async -> Void

  init(
    budget: any ReceiptBudgetProviding,
    pillars: [BudgetPillar],
    categories: [ExpenseCategoryResponse],
    onImportCompleted: @escaping @MainActor () async -> Void
  ) {
    _viewModel = State(initialValue: ReceiptBatchImportViewModel(budget: budget, pillars: pillars, categories: categories))
    self.onImportCompleted = onImportCompleted
  }

  var body: some View {
    NavigationStack {
      List {
        if viewModel.entries.isEmpty, !viewModel.didCommit {
          sourceSection
        }
        if viewModel.isScanning {
          Section {
            HStack(spacing: 12) {
              ProgressView().accessibilityHidden(true)
              Text("Reading your receipts…").foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .accessibilityElement(children: .combine)
          }
        }
        if !viewModel.warnings.isEmpty {
          Section("Notes") {
            ForEach(Array(viewModel.warnings.enumerated()), id: \.offset) { _, warning in
              Text(warning).typography(.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }
          }
        }
        if viewModel.didCommit {
          committedSection
        } else {
          Group {
            if let currency = viewModel.question {
              questionSection(currency)
            }
            ForEach($viewModel.entries) { $entry in
              ReceiptEntrySection(entry: $entry, viewModel: viewModel)
            }
            if !viewModel.entries.isEmpty, viewModel.entries.count < ReceiptBatchImportViewModel.maxImages {
              Section { cameraButton("Scan another receipt") }
            }
          }
          .disabled(viewModel.isCommitting)
        }
      }
      .scrollDismissesKeyboard(.interactively)
      // Above the keyboard, and in sight wherever the list is scrolled to.
      .safeAreaInset(edge: .bottom) {
        if let message = viewModel.errorMessage {
          FormErrorBanner(message: message)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
      }
      .task(id: viewModel.budgetMonths) { await viewModel.checkBudgets() }
      .aiConsentGate("Receipt scanning")
      .navigationTitle("Scan receipts")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
        if !viewModel.entries.isEmpty, !viewModel.didCommit {
          ToolbarItem(placement: .confirmationAction) {
            Button("Add") {
              Task {
                await viewModel.commit()
                if viewModel.didCommit { await onImportCompleted() }
              }
            }
            .disabled(
              viewModel.isCommitting || viewModel.isScanning || viewModel.isAnswering || viewModel.selectedLineCount == 0
            )
            .accessibilityIdentifier("receiptBatch.commit")
          }
        }
      }
      .fullScreenCover(isPresented: $isCameraPresented) {
        DocumentCameraView(
          onScan: { pages in
            isCameraPresented = false
            Task { await viewModel.scanCaptured(pages) }
          },
          onCancel: { isCameraPresented = false },
          onFailure: {
            isCameraPresented = false
            viewModel.cameraFailed()
          }
        )
        .ignoresSafeArea()
      }
    }
  }

  // MARK: - Photos

  private var sourceSection: some View {
    Section {
      cameraButton("Scan with the camera")
      PhotosPicker(
        selection: $viewModel.pickedItems,
        maxSelectionCount: ReceiptBatchImportViewModel.maxImages,
        matching: .images,
        photoLibrary: .shared()
      ) {
        Label("Choose from library", systemImage: "photo.on.rectangle.angled")
      }
      .disabled(viewModel.isScanning)
      .accessibilityIdentifier("receiptBatch.pick")
    } header: {
      Text("Receipts")
    } footer: {
      Text(
        """
        Up to \(ReceiptBatchImportViewModel.maxImages) receipts, one per page. Itemised receipts become one \
        expense per item. Photos are read and discarded. They are never stored.
        """
      )
    }
  }

  /// Nothing on a device without a camera.
  @ViewBuilder
  private func cameraButton(_ title: LocalizedStringKey) -> some View {
    if CameraCaptureView.isAvailable {
      Button {
        Task {
          if await DocumentCameraView.isAllowed() {
            isCameraPresented = true
          } else {
            viewModel.cameraFailed()
          }
        }
      } label: {
        Label(title, systemImage: "doc.text.viewfinder")
      }
      .disabled(viewModel.isScanning)
      .accessibilityIdentifier("receiptBatch.camera")
    }
  }

  // MARK: - Currency

  /// Asked once, for all the receipts and months that need it.
  private func questionSection(_ currency: String) -> some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        Text("Your receipts include amounts in \(currency).")
        BudgetCurrencyQuestion(
          currency: currency, didFail: viewModel.didAnswerFail, isAnswering: viewModel.isAnswering,
          onYes: viewModel.confirmBudgetCurrency, onNo: viewModel.declineBudgetCurrency
        )
        Text("Yes changes the budget used for \(Self.months(viewModel.questionMonths)).")
          .foregroundStyle(AppTheme.Colors.secondaryText)
        if viewModel.didAnswerFail, !viewModel.changedMonths.isEmpty {
          Text("Already changed to \(currency): \(Self.months(viewModel.changedMonths)).")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .typography(.small)
    }
  }

  /// "November 2026 and December 2026", in the app's language.
  private static func months(_ dates: [Date]) -> String {
    let locale = MoneyFormatter.defaultLocale
    return dates.sorted()
      .map { $0.formatted(.dateTime.month(.wide).year().locale(locale)) }
      .formatted(.list(type: .and).locale(locale))
  }

  private var committedSection: some View {
    Section {
      Label(viewModel.commitSummary, systemImage: "checkmark.circle")
        .foregroundStyle(AppTheme.Colors.success)
      Button("Done") { dismiss() }
    }
  }
}

/// One receipt: its date, what its currency means, and its expenses.
private struct ReceiptEntrySection: View {
  @Binding var entry: ReceiptBatchEntry
  let viewModel: ReceiptBatchImportViewModel

  var body: some View {
    Section {
      if viewModel.isRepeated(entry) {
        Label(
          "This receipt was scanned twice. What the first one already has is skipped.", systemImage: "doc.on.doc"
        )
        .typography(.small)
        .foregroundStyle(AppTheme.Colors.warning)
      }
      if let warning = entry.reconciliationWarning {
        Label(warning, systemImage: "exclamationmark.triangle")
          .typography(.small)
          .foregroundStyle(AppTheme.Colors.warning)
      }
      DatePicker("Date", selection: $entry.occurredOn, displayedComponents: .date)
        .accessibilityIdentifier("receiptBatch.date")
      currencyRow
      if let suggestion = entry.suggestion, entry.lines.contains(where: { $0.pillar == suggestion.pillar }) {
        SuggestedPillarCaption(basis: suggestion.basis)
      }
      ForEach($entry.lines) { $line in
        ReceiptLineRows(
          line: $line, currency: MoneyFormatter.resolvedCode(entry.currency), pillars: viewModel.pillars,
          categories: viewModel.categories
        )
      }
      if let notes = entry.notes {
        DisclosureGroup("Notes") {
          Text(notes).typography(.small).foregroundStyle(AppTheme.Colors.secondaryText)
        }
      }
    } header: {
      Text(entry.merchant)
    } footer: {
      if entry.isSingleLine {
        Text("Read as one expense.")
      } else {
        let total = MoneyFormatter.string(viewModel.includedTotal(of: entry), currencyCode: entry.currency)
        Text("Selected: \(entry.lines.filter(\.isIncluded).count) of \(entry.lines.count) items · \(total)")
      }
    }
  }

  @ViewBuilder
  private var currencyRow: some View {
    switch viewModel.currencyState(of: entry) {
    // The question has a section of its own.
    case .asIs, .question:
      EmptyView()
    case .checking:
      HStack(spacing: 8) {
        ProgressView().accessibilityHidden(true)
        Text("Checking your budget’s currency…").typography(.small)
      }
      .accessibilityElement(children: .combine)
    case .unchecked:
      Text("Couldn’t check your budget’s currency. It is checked again when you add the expenses.")
        .typography(.small)
        .foregroundStyle(AppTheme.Colors.secondaryText)
    case let .foreign(currency):
      VStack(alignment: .leading, spacing: 10) {
        Text("This receipt is in \(currency).")
        ExchangeRateField(
          currency: currency, budgetCurrency: entry.budgetCurrency, text: $entry.exchangeRateText,
          savedAmount: viewModel.convertedTotal(of: entry)
        )
      }
      .typography(.small)
    }
  }
}

/// One editable expense of a receipt, as rows of the list: a picker's whole row
/// can then be tapped, and nothing is cut off at the largest text sizes.
private struct ReceiptLineRows: View {
  @Binding var line: ReceiptExpenseLine
  /// The receipt's currency, which the amount is in.
  let currency: String?
  let pillars: [BudgetPillar]
  let categories: [ExpenseCategoryResponse]

  private enum Field { case title, amount }

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @FocusState private var focus: Field?

  private var fittingCategories: [ExpenseCategoryResponse] {
    categories.fitting(line.pillar)
  }

  var body: some View {
    HStack(spacing: 12) {
      TextField("Description", text: $line.title, axis: .vertical)
        .lineLimit(1...3)
        .focused($focus, equals: .title)
        .foregroundStyle(line.isIncluded ? AppTheme.Colors.foreground : AppTheme.Colors.secondaryText)
        .accessibilityIdentifier("receiptBatch.title")
        // Not of the whole row: a tap beside the switch is meant for the switch.
        .background { rowTarget(for: .title) }
      Toggle("Include \(line.title)", isOn: $line.isIncluded)
        .labelsHidden()
        .accessibilityIdentifier("receiptBatch.include")
    }
    .listRowSeparator(line.isIncluded ? .hidden : .automatic, edges: .bottom)

    if line.isIncluded {
      amountRow
        .listRowSeparator(.hidden, edges: .bottom)

      Picker("Pillar", selection: Binding(
        get: { line.pillar },
        set: { line.setPillar($0, categories: categories) }
      )) {
        ForEach(pillars, id: \.self) { pillar in
          Text(pillar.title).tag(pillar)
        }
      }
      .listRowSeparator(fittingCategories.isEmpty ? .automatic : .hidden, edges: .bottom)
      .accessibilityIdentifier("receiptBatch.pillar")

      if !fittingCategories.isEmpty {
        Picker("Category", selection: $line.categoryId) {
          Text("None").tag(String?.none)
          ForEach(fittingCategories) { category in
            Text(category.name).tag(Optional(category.id))
          }
        }
        .accessibilityIdentifier("receiptBatch.category")
      }
    }
  }

  private var amountRow: some View {
    let label = currency.map { Text("Amount in \($0)") } ?? Text("Amount")
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(spacing: 12))
    return layout {
      label.accessibilityHidden(true)
      TextField("0.00", text: $line.amount)
        .monospacedDigit()
        .keyboardType(.decimalPad)
        .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        .focused($focus, equals: .amount)
        .accessibilityLabel(label)
        .accessibilityIdentifier("receiptBatch.amount")
    }
    .background { rowTarget(for: .amount) }
  }

  /// A field is only as high as its text, so the row around it takes the tap.
  private func rowTarget(for field: Field) -> some View {
    Color.clear
      .contentShape(.rect)
      .padding(.vertical, -11)
      .onTapGesture { focus = field }
      .accessibilityHidden(true)
  }
}
