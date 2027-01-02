import SwiftUI
import StockPlanShared

struct TaxProfileSetupSheet: View {
  private struct AccountDraft: Identifiable {
    let id: String
    let displayName: String
    let broker: String
    var wrapper: TaxAccountWrapper
    var lotSelectionMethod: TaxLotSelectionMethod
  }

  @Environment(\.dismiss) private var dismiss
  let service: TaxServiceProtocol
  let context: TaxProfileContextResponse
  let onSaved: () -> Void

  @State private var filingStatus: TaxFilingStatus
  @State private var numbers: TaxProfileNumberFields
  @State private var capitalGainsTaxationMode: TaxCapitalGainsTaxationMode
  @State private var churchTaxRate: Decimal
  @State private var accounts: [AccountDraft]
  @State private var isSaving = false
  @State private var errorMessage: String?

  init(
    service: TaxServiceProtocol,
    context: TaxProfileContextResponse,
    onSaved: @escaping () -> Void
  ) {
    self.service = service
    self.context = context
    self.onSaved = onSaved
    let profile = context.profile?.profile
    _filingStatus = State(initialValue: profile?.filingStatus ?? .single)
    _numbers = State(initialValue: TaxProfileNumberFields(profile: profile))
    _capitalGainsTaxationMode = State(initialValue: profile?.capitalGainsTaxationMode ?? .jurisdictionDefault)
    _churchTaxRate = State(initialValue: profile?.churchTaxRate ?? 0)
    _accounts = State(initialValue: context.accounts.map {
      AccountDraft(
        id: $0.id,
        displayName: $0.displayName,
        broker: $0.broker,
        wrapper: $0.wrapper,
        lotSelectionMethod: $0.lotSelectionMethod
      )
    })
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          LabeledContent("Jurisdiction", value: context.jurisdiction.displayName)
          LabeledContent("Tax year", value: String(context.taxYear))
          Picker("Filing status", selection: $filingStatus) {
            ForEach(TaxFilingStatus.allCases, id: \.self) { status in
              Text(status.displayName).tag(status)
            }
          }
          TextField("Estimated taxable income", text: $numbers.estimatedIncome)
            .keyboardType(.decimalPad)
          LabeledContent("Reporting currency", value: context.defaultReportingCurrency)
        } header: {
          Text("Tax household")
        } footer: {
          Text("Use a reasonable full-year estimate. You can revise it whenever your circumstances change.")
        }

        Section("Tax rates") {
          if context.jurisdiction == .unitedStates {
            percentageField("Short-term capital gains", text: $numbers.shortTermRate)
            percentageField("Long-term capital gains", text: $numbers.longTermRate)
          } else if context.jurisdiction != .germany {
            percentageField("Marginal income tax rate", text: $numbers.primaryRate)
          }
          if context.jurisdiction == .portugal {
            Picker("Securities taxation", selection: $capitalGainsTaxationMode) {
              Text("Use legal default").tag(TaxCapitalGainsTaxationMode.jurisdictionDefault)
              Text("28% autonomous taxation").tag(TaxCapitalGainsTaxationMode.autonomous)
              Text("Aggregate with income").tag(TaxCapitalGainsTaxationMode.aggregateWithIncome)
            }
          }
        }

        if context.jurisdiction == .germany {
          Section {
            TextField("Remaining saver allowance", text: $numbers.remainingAllowance)
              .keyboardType(.decimalPad)
            Picker("Church tax", selection: $churchTaxRate) {
              Text("None").tag(Decimal.zero)
              Text("8%").tag(Decimal(string: "0.08")!)
              Text("9%").tag(Decimal(string: "0.09")!)
            }
          } header: {
            Text("German capital income")
          } footer: {
            Text("Enter only the saver allowance still unused across all banks and brokers. Leave it blank if unknown. Church tax varies by federal state and denomination.")
          }
        }

        Section("Prior loss carryovers") {
          TextField("Short-term", text: $numbers.shortLossCarryover).keyboardType(.decimalPad)
          TextField("Long-term", text: $numbers.longLossCarryover).keyboardType(.decimalPad)
        }

        Section {
          if accounts.isEmpty {
            ContentUnavailableView("No investment accounts", systemImage: "tray")
          }
          ForEach($accounts) { $account in
            VStack(alignment: .leading, spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName).font(.headline)
                Text(account.broker).font(.caption).foregroundStyle(.secondary)
              }
              Picker("Tax treatment", selection: $account.wrapper) {
                ForEach(TaxAccountWrapper.allCases, id: \.self) { wrapper in
                  Text(wrapper.displayName).tag(wrapper)
                }
              }
              if context.jurisdiction == .germany {
                LabeledContent("Lot selection", value: "FIFO per depot")
              } else {
                Picker("Lot selection", selection: $account.lotSelectionMethod) {
                  ForEach(TaxLotSelectionMethod.allCases, id: \.self) { method in
                    Text(method.displayName).tag(method)
                  }
                }
              }
            }
            .padding(.vertical, 4)
          }
        } header: {
          Text("Account classification")
        } footer: {
          Text("Unknown accounts keep recommendations in preview mode. Select the legal wrapper shown by your broker or custodian.")
        }
      }
      .navigationTitle(context.profile == nil ? "Set up tax profile" : "Tax profile")
      .navigationBarTitleDisplayMode(.inline)
      .hideKeyboardButton()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(isSaving || !canSave)
        }
      }
      .overlay { if isSaving { ProgressView().controlSize(.large) } }
      .alert("Could not save profile", isPresented: Binding(
        get: { errorMessage != nil },
        set: { if !$0 { errorMessage = nil } }
      )) { Button("OK", role: .cancel) {} } message: { Text(errorMessage ?? "") }
    }
  }

  private var canSave: Bool {
    numbers.values(for: context.jurisdiction) != nil
      && !accounts.isEmpty
      && accounts.allSatisfy { $0.wrapper != .unknown }
  }

  private func percentageField(_ title: String, text: Binding<String>) -> some View {
    HStack {
      TextField(title, text: text).keyboardType(.decimalPad)
      Text("%").foregroundStyle(.secondary)
    }
  }

  private func save() async {
    guard let values = numbers.values(for: context.jurisdiction) else { return }
    isSaving = true
    defer { isSaving = false }
    let existingMembers = context.profile?.profile.members ?? []
    let members = existingMembers.isEmpty
      ? [TaxHouseholdMember(id: "self", displayName: "You", relationship: "self")]
      : existingMembers
    let ownerID = members[0].id
    let existingByAccount = Dictionary(uniqueKeysWithValues:
      (context.profile?.profile.accounts ?? []).map { ($0.accountId, $0) }
    )
    let classifications = accounts.map { account in
      let existing = existingByAccount[account.id]
      return TaxAccountClassification(
        id: existing?.id ?? account.id,
        accountId: account.id,
        ownerMemberId: existing?.ownerMemberId ?? ownerID,
        wrapper: account.wrapper,
        countryWrapperCode: existing?.countryWrapperCode,
        lotSelectionMethod: context.jurisdiction == .germany ? .fifo : account.lotSelectionMethod
      )
    }
    let request = TaxProfileRequest(
      jurisdiction: context.jurisdiction,
      taxYear: context.taxYear,
      filingStatus: filingStatus,
      reportingCurrency: context.defaultReportingCurrency,
      estimatedTaxableIncome: values.estimatedIncome,
      marginalIncomeTaxRate: values.primaryRate,
      shortTermCapitalGainsRate: values.shortTermRate,
      longTermCapitalGainsRate: values.longTermRate,
      capitalGainsTaxationMode: context.jurisdiction == .portugal ? capitalGainsTaxationMode : nil,
      remainingCapitalIncomeAllowance: values.remainingAllowance,
      churchTaxRate: context.jurisdiction == .germany && churchTaxRate > 0 ? churchTaxRate : nil,
      priorShortTermLossCarryover: values.shortLossCarryover,
      priorLongTermLossCarryover: values.longLossCarryover,
      members: members,
      accounts: classifications
    )
    do {
      _ = try await service.saveProfile(request)
      onSaved()
      dismiss()
    } catch {
      errorMessage = "Check the entered rates and account classifications, then try again."
    }
  }
}

private extension TaxJurisdiction {
  var displayName: String {
    switch self {
    case .unitedStates: "United States"
    case .portugal: "Portugal"
    case .spain: "Spain"
    case .germany: "Germany"
    case .france: "France"
    case .italy: "Italy"
    }
  }
}

private extension TaxFilingStatus {
  var displayName: String {
    switch self {
    case .single: "Single"
    case .marriedJoint: "Married, filing jointly"
    case .marriedSeparate: "Married, filing separately"
    case .domesticPartnership: "Domestic partnership"
    }
  }
}

private extension TaxAccountWrapper {
  var displayName: String {
    switch self {
    case .taxable: "Taxable brokerage"
    case .traditionalIRA: "Traditional IRA"
    case .rothIRA: "Roth IRA"
    case .pension: "Pension"
    case .taxExempt: "Tax exempt"
    case .countrySpecific: "Country-specific wrapper"
    case .unknown: "Choose treatment"
    }
  }
}

private extension TaxLotSelectionMethod {
  var displayName: String {
    switch self {
    case .fifo: "FIFO"
    case .lifo: "LIFO"
    case .specificID: "Specific ID"
    case .jurisdictionDefault: "Jurisdiction default"
    }
  }
}
