import Factory
import RevenueCat
import StockPlanShared
import SwiftUI

/// The annual filing pack: pick a year, see the exact numbers the national
/// form will carry, then generate the PDF or CSV through the report queue.
/// Numbers come from `GET /v1/tax/filing/preview`; generation reuses the
/// existing reports flow with `kind: .annualFilingPack`.
struct TaxFilingPackSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @InjectedObservable(\Container.billingManager) private var billingManager

  static let paymentReceived: LocalizedStringResource = "Payment received. Your tax pack will appear shortly."

  @State private var model: TaxFilingPackViewModel
  @State private var isPaywallPresented = false

  init(service: TaxServiceProtocol, taxYear: Int = TaxFilingPackViewModel.defaultTaxYear()) {
    _model = State(
      initialValue: TaxFilingPackViewModel(
        service: service, billing: Container.shared.billingManager(), taxYear: taxYear
      )
    )
  }

  private var years: [Int] {
    let current = Calendar.current.component(.year, from: Date())
    return Array((current - 3)...current).reversed()
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("Tax year", selection: $model.taxYear) {
            ForEach(years, id: \.self) { Text(String($0)).tag($0) }
          }
          .onChange(of: model.taxYear) {
            Task { await model.open() }
          }
        }

        switch model.state {
        case _ where model.isAwaitingPack:
          Section {
            Label {
              Text(Self.paymentReceived)
            } icon: {
              Image(systemName: "clock").foregroundStyle(.secondary)
            }
            if let error = model.awaitedPackError {
              Text(error).font(.footnote).foregroundStyle(.secondary)
            }
          }
        case .idle, .loading:
          Section { ProgressView("Building your pack…") }
        case .paywalled:
          Section {
            VStack(alignment: .leading, spacing: 10) {
              Label("Annual filing pack", systemImage: "lock.doc")
                .font(.headline)
              Text("Pro turns your imported trades and dividends into the numbers your tax return asks for.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
              Button("Unlock with Pro") { isPaywallPresented = true }
                .buttonStyle(.borderedProminent)
              if let package = model.package {
                Button {
                  Task { await model.buy() }
                } label: {
                  if model.isBuying {
                    ProgressView()
                  } else {
                    Text("Buy the \(String(model.taxYear)) pack · \(package.storeProduct.localizedPriceString)")
                  }
                }
                .buttonStyle(.bordered)
                .disabled(model.isBuying || billingManager.isPurchasing)
                Text("One tax year, no subscription. Unlocks this preview and the PDF/CSV for \(String(model.taxYear)).")
                  .font(.footnote)
                  .foregroundStyle(.secondary)
              }
              if let message = billingManager.errorMessage, !message.isEmpty {
                Text(message).font(.footnote).foregroundStyle(AppTheme.Colors.danger)
              }
            }
            .padding(.vertical, 6)
          }
        case .profileIncomplete:
          Section {
            Label("Complete your tax profile for \(String(model.taxYear)) first.", systemImage: "person.text.rectangle")
            Text("The pack needs your jurisdiction and reporting currency.")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        case .unsupported(let message), .failed(let message):
          Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        case .loaded(let preview):
          summarySection(preview)
          ForEach(preview.sections, id: \.id) { section in
            sectionView(section)
          }
          Section {
            Button {
              Task { await model.generate(format: .pdf) }
            } label: {
              Label("Generate PDF", systemImage: "doc.richtext")
            }
            Button {
              Task { await model.generate(format: .csv) }
            } label: {
              Label("Generate CSV", systemImage: "tablecells")
            }
            if let queued = model.queuedReport {
              Text("Queued \(queued.format.rawValue.uppercased()) for \(String(queued.taxYear)). It appears under Reports when ready.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          } footer: {
            Text(preview.disclaimer)
          }
          .disabled(model.isGenerating)
        }
      }
      .navigationTitle("Filing pack")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
      .task {
        await model.open()
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { Task { await model.resume() } }
      }
      .onChange(of: model.isAwaitingPack) { _, isAwaitingPack in
        if isAwaitingPack { AccessibilityNotification.Announcement(String(localized: Self.paymentReceived)).post() }
      }
      .sheet(isPresented: $isPaywallPresented) { PaywallView(billingManager: billingManager) }
      .alert("Could not generate", isPresented: Binding(get: { model.generateError != nil }, set: { if !$0 { model.generateError = nil } })) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.generateError ?? "")
      }
    }
  }

  @ViewBuilder
  private func summarySection(_ preview: FilingPackPreviewResponse) -> some View {
    Section {
      LabeledContent("Form", value: preview.formName)
      LabeledContent("Rule pack", value: preview.rulePackVersion)
      metricRow("Realised gain", preview.summary["totalGain"], currency: preview.reportingCurrency)
      metricRow("Dividends (gross)", preview.summary["totalDividendsGross"], currency: preview.reportingCurrency)
      metricRow("Tax withheld abroad", preview.summary["totalWithholding"], currency: preview.reportingCurrency)
      if preview.unsupportedCount > 0 {
        Label("\(preview.unsupportedCount) row(s) need a manual check", systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange)
      }
    } header: {
      Text("\(String(preview.taxYear)) · \(preview.jurisdiction.rawValue)")
    } footer: {
      if TaxFilingPackViewModel.isYearOpen(preview.taxYear) {
        Text("Provisional: \(String(preview.taxYear)) is not closed yet. The numbers grow as you import trades and dividends; file from the final pack next spring.")
      }
    }
  }

  @ViewBuilder
  private func sectionView(_ section: FilingPackSectionDTO) -> some View {
    Section {
      if section.rows.isEmpty {
        Text("No rows").foregroundStyle(.secondary)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
              ForEach(section.columns, id: \.self) { column in
                Text(column).font(.caption).foregroundStyle(.secondary)
              }
            }
            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
              GridRow {
                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                  Text(cell).font(.callout.monospacedDigit())
                }
              }
            }
          }
        }
      }
      ForEach(section.notes, id: \.self) { note in
        Text(note).font(.footnote).foregroundStyle(.secondary)
      }
    } header: {
      Text(section.title)
    }
  }

  private func metricRow(_ title: String, _ value: Decimal?, currency: String) -> some View {
    LabeledContent(title) {
      Text((value ?? 0).formatted(.currency(code: currency)))
        .monospacedDigit()
    }
  }
}

/// The part of billing that sells a tax pack.
@MainActor
protocol TaxPackBilling: AnyObject {
  func taxPackPackage(taxYear: Int) async -> Package?
  func purchaseTaxPack(_ package: Package) async -> Bool
  func isTaxPackPaid(taxYear: Int) async -> Bool
  func forgetTaxPack(taxYear: Int)
}

extension BillingManager: TaxPackBilling {}

@Observable
@MainActor
final class TaxFilingPackViewModel {
  nonisolated deinit {}

  enum State: Equatable {
    case idle
    case loading
    case loaded(FilingPackPreviewResponse)
    case paywalled
    case profileIncomplete
    case unsupported(String)
    case failed(String)
  }

  var taxYear: Int
  var state: State = .idle
  var isGenerating = false
  var queuedReport: TaxReportResponse?
  var generateError: String?
  /// The store's pack for the selected year.
  private(set) var package: Package?
  private(set) var isBuying = false

  /// Paid for, and the server does not have the pack yet or does not answer. Then the pack is not
  /// offered again.
  var isAwaitingPack: Bool {
    guard isPaid else { return false }
    switch state {
    case .idle, .loading, .paywalled, .failed: return true
    case .loaded, .profileIncomplete, .unsupported: return false
    }
  }

  /// The server's last word, once nothing asks it any more.
  var awaitedPackError: String? { isAwaitingPack && pollings == 0 ? serverError : nil }

  /// The selected year is paid for, and the server has not opened it yet.
  private var isPaid = false
  private var pollings = 0
  private var serverError: String?

  private let service: TaxServiceProtocol
  private let billing: any TaxPackBilling
  private let polls: Int
  private let pollDelay: Duration

  /// The year people are dealing with right now: during the filing window
  /// (January–June) that is last year's return; from July the year in
  /// progress, which the preview can already show and the pack can be bought for.
  static func defaultTaxYear(on date: Date = Date(), calendar: Calendar = .current) -> Int {
    let year = calendar.component(.year, from: date)
    return calendar.component(.month, from: date) <= 6 ? year - 1 : year
  }

  /// True while the tax year has not ended, so its numbers are still moving.
  static func isYearOpen(_ taxYear: Int, on date: Date = Date(), calendar: Calendar = .current) -> Bool {
    taxYear >= calendar.component(.year, from: date)
  }

  init(
    service: TaxServiceProtocol, billing: any TaxPackBilling, taxYear: Int,
    polls: Int = 6, pollDelay: Duration = .seconds(2)
  ) {
    self.service = service
    self.billing = billing
    self.taxYear = taxYear
    self.polls = polls
    self.pollDelay = pollDelay
  }

  /// When the sheet opens, and when another year is selected.
  func open() async {
    let year = taxYear
    // Nothing of the other year stays: not its figures, and not its pack under this year's name.
    state = .loading
    queuedReport = nil
    package = nil
    isPaid = false
    let isPaidAlready = await billing.isTaxPackPaid(taxYear: year)
    guard year == taxYear else { return }
    guard !isPaidAlready else { return await awaitPack(of: year) }
    await load()
    let package = await billing.taxPackPackage(taxYear: year)
    if year == taxYear { self.package = package }
  }

  func buy() async {
    guard let package, !isBuying else { return }
    let year = taxYear
    isBuying = true
    defer { isBuying = false }
    guard await billing.purchaseTaxPack(package) else { return }
    await awaitPack(of: year)
  }

  /// The app is in front again, maybe with a connection.
  func resume() async {
    guard isAwaitingPack, pollings == 0 else { return }
    let year = taxYear
    _ = await billing.isTaxPackPaid(taxYear: year)
    guard isAwaitingPack, pollings == 0 else { return }
    await awaitPack(of: year)
  }

  func load() async {
    let year = taxYear
    state = .loading
    queuedReport = nil
    serverError = nil
    let (answer, error) = await preview(of: year)
    switch answer {
    case .loaded, .profileIncomplete, .unsupported: billing.forgetTaxPack(taxYear: year)
    case .idle, .loading, .paywalled, .failed: break
    }
    guard year == taxYear else { return }
    state = answer
    serverError = error
  }

  /// The second value is an error that the server itself has answered.
  private func preview(of year: Int) async -> (State, String?) {
    do {
      return (.loaded(try await service.filingPreview(taxYear: year)), nil)
    } catch let TaxServiceError.http(statusCode, _) {
      switch statusCode {
      case 402, 403: return (.paywalled, nil)
      // The server looks at the access first, so these two have it.
      case 409: return (.profileIncomplete, nil)
      case 422: return (.unsupported("The filing pack is not available for your jurisdiction yet."), nil)
      default:
        let message = "The server returned \(statusCode)."
        return (.failed(message), message)
      }
    } catch {
      return (.failed(error.localizedDescription), nil)
    }
  }

  /// The webhook that grants the pack lands a moment after the store confirms the charge, so keep
  /// asking until the preview is there. The connection that failed after the payment can fail here
  /// too. Asking billing sends RevenueCat a payment that it does not have yet.
  private func awaitPack(of year: Int) async {
    guard year == taxYear else { return }
    isPaid = true
    pollings += 1
    defer { pollings -= 1 }
    for poll in 1 ... max(1, polls) {
      await load()
      guard poll < polls, isAwaitingPack else { return }
      try? await Task.sleep(for: pollDelay)
      // Another polling can have loaded the pack meanwhile.
      guard isAwaitingPack, year == taxYear, !Task.isCancelled else { return }
      _ = await billing.isTaxPackPaid(taxYear: year)
      guard isAwaitingPack, year == taxYear else { return }
    }
  }

  func generate(format: TaxReportFormat) async {
    isGenerating = true
    defer { isGenerating = false }
    do {
      queuedReport = try await service.createReport(.init(taxYear: taxYear, kind: .annualFilingPack, format: format))
    } catch {
      generateError = error.localizedDescription
    }
  }
}
