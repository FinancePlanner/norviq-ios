import SwiftUI
import StockPlanShared

struct EditCryptoHoldingSheet: View {
    @ObservedObject var viewModel: CryptoViewModel
    let holding: CryptoPortfolioItemResponse
    @Environment(\.dismiss) private var dismiss

    @State private var fields: HoldingNumberFields
    @State private var isSaving = false

    init(viewModel: CryptoViewModel, holding: CryptoPortfolioItemResponse) {
        self.viewModel = viewModel
        self.holding = holding
        _fields = State(initialValue: HoldingNumberFields(quantity: holding.quantity, price: holding.averageBuyPrice))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Asset Info") {
                    HStack {
                        Text("Symbol")
                        Spacer()
                        Text(holding.symbol).bold()
                    }
                    HStack {
                        Text("Name")
                        Spacer()
                        Text(holding.name).foregroundStyle(.secondary)
                    }
                }

                Section("Position") {
                    TextField("Quantity", text: $fields.quantity)
                        .keyboardType(.decimalPad)
                    TextField("Average Buy Price (USD)", text: $fields.price)
                        .keyboardType(.decimalPad)
                }
            }
            .navigationTitle("Edit Holding")
            .navigationBarTitleDisplayMode(.inline)
            .hideKeyboardButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                    }
                    .disabled(fields.parsed() == nil || isSaving)
                }
            }
            .overlay {
                if isSaving {
                    ProgressView()
                        .padding()
                        .background(.ultraThinMaterial)
                        .clipShape(.rect(cornerRadius: 8))
                }
            }
        }
    }

    private func save() {
        guard let numbers = fields.parsed() else { return }
        isSaving = true
        Task {
            let success = await viewModel.updateHolding(
                itemId: holding.id,
                symbol: holding.symbol,
                name: holding.name,
                quantity: numbers.quantity,
                price: numbers.price
            )
            isSaving = false
            if success {
                dismiss()
            }
        }
    }
}
