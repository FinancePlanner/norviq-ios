//
//  StockDetailsScreen.swift
//  financeplan
//
//  Created by Fernando Correia on 10.03.26.
//

import Combine
import Factory
import PostHog
import SwiftUI
import StockPlanShared
import SwiftData

struct StockDetailScreen: View {
    let stockId: String
    let initialSymbol: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @InjectedObservable(\Container.billingManager) private var billingManager
    @InjectedObservable(\Container.cadenceStore) private var cadenceStore
    @State private var viewModel = StockDetailsViewModel()
    @State private var activeSheet: ActiveSheet?
    @State private var isPaywallPresented = false
    @State private var selectedTab: StockDetailTab = .overview
    @State private var selectedScenario: StockProjectionScenarioKind = .base
    @State private var selectedStatementPeriod: StockFinancialStatementPeriod = .fy
    @State private var pendingDCFValuation: DCFValuationPreset?
    @State private var isConfirmingDCFValuationApply = false
    /// The monthly Cadence card to share, once a ready reading has loaded.
    /// Its image is rendered only when the share sheet asks for it.
    @State private var cadenceShareItem: CadenceShareItem?
    private let quoteRefreshTimer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    private enum ActiveSheet: String, Identifiable {
        case editValuation
        case editPosition
        case sellPosition
        case editAnalysis
        case editDCF

        var id: String { rawValue }
    }

    private var isShowingLoadingState: Bool {
        viewModel.isLoading && viewModel.details == nil
    }

    private var loadErrorMessage: String? {
        guard viewModel.details == nil else { return nil }
        return viewModel.errorMessage
    }

    var body: some View {
        rootContent
        .vigilNavigationTitle(viewModel.details?.symbol ?? initialSymbol)
        .vigilInlineNavigationBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                shareMenu
            }
        }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
        }
        .sheet(isPresented: $isPaywallPresented) {
            PaywallView(billingManager: billingManager)
        }
        .confirmationDialog(
            "Replace valuation with DCF values?",
            isPresented: $isConfirmingDCFValuationApply,
            titleVisibility: .visible
        ) {
            Button("Replace with DCF values", role: .destructive) {
                applyPendingDCFValuation()
            }
            Button("Cancel", role: .cancel) {
                pendingDCFValuation = nil
            }
        } message: {
            Text("This replaces the current bear, base, and bull ranges. Rationale and target date stay unchanged.")
        }
        .task {
            await loadStockDetails()
        }
        .task(id: selectedTab) {
            await loadSupplementaryData(for: selectedTab)
        }
        .task {
            if cadenceStore.needsProbe {
                await cadenceStore.load()
            }
        }
        .task(id: cadenceShareKey) {
            await loadCadenceShareItem()
        }
        .onChange(of: cadenceStore.isAvailable) { _, isAvailable in
            if !isAvailable, selectedTab == .cadence {
                selectedTab = .overview
            }
        }
        .onReceive(quoteRefreshTimer) { _ in
            refreshQuoteIfActive()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshQuoteIfActive()
            }
        }
        .onChange(of: viewModel.isStaleStock) { _, isStale in
            if isStale {
                recoverFromStaleStock()
            }
        }
    }

    /// The cached position no longer exists server-side: purge the stale row,
    /// let the portfolio resync, and pop back instead of dead-ending on
    /// "Stock not found".
    private func recoverFromStaleStock() {
        do {
            try SwiftDataPortfolioLocalStore(context: modelContext).delete(id: stockId)
        } catch {
            // Row purge is best-effort; the reconcile on reload also removes it.
        }
        NotificationCenter.default.post(
            name: .stalePositionPurged,
            object: nil,
            userInfo: ["symbol": initialSymbol]
        )
        NotificationCenter.default.post(name: .portfolioDataDidChange, object: nil)
        dismiss()
    }

    @ViewBuilder
    private var rootContent: some View {
        if isShowingLoadingState {
                ProgressView("Loading stock...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if let loadErrorMessage {
            ErrorRetryView(message: loadErrorMessage, onRetry: retryLoad)
        } else {
            content
        }
    }

    private var shareMenu: some View {
        Group {
            if let shareSnapshot = viewModel.shareSnapshot {
                let symbol = viewModel.details?.symbol ?? initialSymbol
                let shareURL = ShareURLBuilder.stock(symbol: symbol)
                Menu {
                    ShareLink(
                        item: shareURL,
                        subject: Text(shareSnapshot.title),
                        message: Text(shareSnapshot.body),
                        preview: SharePreview(
                            shareSnapshot.title,
                            image: Image(systemName: "doc.text")
                        )
                    ) {
                        Label("Snapshot", systemImage: "doc.text")
                    }

                    if let thesisPayload {
                        ShareLink(
                            item: shareURL,
                            subject: Text(thesisPayload.title),
                            message: Text(thesisPayload.body),
                            preview: SharePreview(
                                thesisPayload.title,
                                image: Image(systemName: "quote.bubble")
                            )
                        ) {
                            Label("Thesis", systemImage: "quote.bubble")
                        }
                    }

                    if let fundamentalsPayload {
                        ShareLink(
                            item: shareURL,
                            subject: Text(fundamentalsPayload.title),
                            message: Text(fundamentalsPayload.body),
                            preview: SharePreview(
                                fundamentalsPayload.title,
                                image: Image(systemName: "chart.line.uptrend.xyaxis")
                            )
                        ) {
                            Label("Fundamentals", systemImage: "chart.line.uptrend.xyaxis")
                        }
                    }

                    if let cadenceShareItem {
                        ShareLink(
                            item: cadenceShareItem,
                            message: Text(verbatim: "norviq.org"),
                            preview: SharePreview(
                                Text(verbatim: "\(symbol) · Cadence"),
                                image: Image("NorviqIcon")
                            )
                        ) {
                            // The product name, never translated.
                            Label {
                                Text(verbatim: "Cadence")
                            } icon: {
                                Image(systemName: "chart.line.text.clipboard")
                            }
                        }
                    }

                    if let priceTargetsPayload {
                        ShareLink(
                            item: shareURL,
                            subject: Text(priceTargetsPayload.title),
                            message: Text(priceTargetsPayload.body),
                            preview: SharePreview(
                                priceTargetsPayload.title,
                                image: Image(systemName: "scope")
                            )
                        ) {
                            Label("Price targets", systemImage: "scope")
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share stock snapshot")
            } else {
                Button(action: {}) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(true)
                .accessibilityLabel("Share stock snapshot")
            }
        }
    }

    /// Everything the Cadence share item depends on; a change works it out again.
    private var cadenceShareKey: String {
        let symbol = viewModel.details?.symbol ?? initialSymbol
        let currency = viewModel.marketSnapshot?.currency ?? ""
        return "\(symbol)#\(cadenceStore.isAvailable)#\(cadenceStore.generation)#\(currency)"
    }

    /// The share item appears only with a ready monthly reading in a real
    /// zone; any failure just leaves it out of the menu. The detail comes
    /// from `CadenceStore`'s cache, shared with the Cadence tab, so this is
    /// at most one fetch per symbol per hour. Nothing is rendered here.
    private func loadCadenceShareItem() async {
        guard cadenceStore.isAvailable else {
            cadenceShareItem = nil
            return
        }
        let symbol = viewModel.details?.symbol ?? initialSymbol
        let currency = viewModel.marketSnapshot?.currency
        guard let detail = try? await cadenceStore.detail(for: symbol),
              !Task.isCancelled,
              let model = CadenceShareCardModel(detail: detail, currencyCode: currency)
        else {
            if !Task.isCancelled { cadenceShareItem = nil }
            return
        }
        cadenceShareItem = CadenceShareItem(model: model, currencyCode: currency)
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                VigilPageHeader(
                    watch: .wealth,
                    title: LocalizedStringKey(viewModel.details?.symbol ?? initialSymbol),
                    subtitle: LocalizedStringKey(viewModel.companyProfile?.name ?? ""),
                    // A ticker is a symbol, not a title: SF, never the display serif.
                    titleStyle: .title
                )

                StockDetailHeroCard(
                    details: viewModel.details,
                    companyProfile: viewModel.companyProfile,
                    comparisonProfile: viewModel.primaryComparisonProfile,
                    marketSnapshot: viewModel.marketSnapshot,
                    periodReturns: viewModel.periodReturns
                )

                StockDetailTabBar(
                    selectedTab: $selectedTab,
                    isPro: billingManager.isPro,
                    hiddenTabs: cadenceStore.isAvailable ? [] : [.cadence]
                )

                switch selectedTab {
                case .chart:
                    StockPriceChartTab(
                        series: viewModel.chartSeries,
                        selectedRange: viewModel.selectedChartRange,
                        isLoading: viewModel.isChartLoading,
                        errorMessage: viewModel.chartErrorMessage,
                        onSelectRange: viewModel.switchChartRange
                    )
                case .cadence:
                    CadenceStockTab(
                        symbol: viewModel.details?.symbol ?? initialSymbol,
                        currencyCode: viewModel.marketSnapshot?.currency,
                        isHeld: (viewModel.details?.shares ?? 0) > 0,
                        isPro: billingManager.isPro,
                        onShowPaywall: { isPaywallPresented = true }
                    )
                case .builder:
                    ProGateView(billingManager: billingManager) {
                        ChartBuilderScreen(
                            symbol: viewModel.details?.symbol ?? initialSymbol,
                            companyName: viewModel.companyProfile?.name
                        )
                    }
                case .overview:
                    StockOverviewTab(
                        symbol: viewModel.details?.symbol ?? initialSymbol,
                        details: viewModel.details,
                        valuation: viewModel.valuation,
                        marketSnapshot: viewModel.marketSnapshot,
                        analystConsensus: viewModel.analystConsensus,
                        analystConsensusMessage: viewModel.analystConsensusMessage,
                        basicFinancials: viewModel.basicFinancials,
                        errorMessage: viewModel.errorMessage,
                        onEditValuation: presentEditValuation,
                        onEditPosition: presentEditPosition,
                        onSellPosition: presentSellPosition
                    )
                case .statements:
                    ProGateView(billingManager: billingManager) {
                        StockFinancialStatementsTab(
                            statements: viewModel.financialStatements,
                            errorMessage: viewModel.financialStatementsMessage,
                            selectedPeriod: $selectedStatementPeriod
                        )
                    }
                case .analysis:
                    ProGateView(billingManager: billingManager) {
                        StockAnalysisTab(
                            details: viewModel.details,
                            profile: viewModel.primaryComparisonProfile,
                            analysisMetrics: viewModel.analysisMetrics,
                            analysisMetricsMessage: viewModel.analysisMetricsMessage,
                            valuation: viewModel.valuation,
                            onEditAnalysis: presentEditAnalysis,
                            onEditDCF: presentEditDCF,
                            onApplyDCFToValuation: applyDCFToValuation
                        )
                    }
                case .forecast:
                    ProGateView(billingManager: billingManager) {
                        StockForecastTab(
                            profile: viewModel.primaryComparisonProfile,
                            selectedScenario: $selectedScenario,
                            onEditDCF: presentEditDCF,
                            onApplyDCFToValuation: applyDCFToValuation
                        )
                    }
                case .compare:
                    ProGateView(billingManager: billingManager) {
                        StockCompareTab(
                            primaryProfile: viewModel.primaryComparisonProfile,
                            peerOptions: viewModel.availablePeerProfiles,
                            comparisonProfiles: viewModel.comparisonProfiles,
                            selectedPeerProfiles: viewModel.selectedPeerProfiles,
                            selectedPeerSymbols: viewModel.selectedPeerSymbols,
                            comparisonChartResponse: viewModel.comparisonChartResponse,
                            selectedComparisonChartRange: viewModel.selectedComparisonChartRange,
                            isComparisonChartLoading: viewModel.isComparisonChartLoading,
                            comparisonChartErrorMessage: viewModel.comparisonChartErrorMessage,
                            onUpdatePeerSymbol: viewModel.updatePeerSymbol,
                            onSelectComparisonChartRange: viewModel.switchComparisonChartRange
                        )
                    }
                case .news:
                    StockNewsTab(news: viewModel.news, defaultSymbol: viewModel.details?.symbol ?? initialSymbol)
                case .sentiment:
                    ProGateView(billingManager: billingManager) {
                        StockSentimentTab(
                            symbol: viewModel.details?.symbol ?? initialSymbol,
                            response: viewModel.tickerSentiment,
                            daily: viewModel.dailySentiment,
                            history: viewModel.sentimentHistory,
                            isLoading: viewModel.isSentimentLoading
                        )
                    }
                case .earnings:
                    ProGateView(billingManager: billingManager) {
                        StockEarningsTab(
                            symbol: viewModel.details?.symbol ?? initialSymbol,
                            earnings: viewModel.stockEarnings,
                            incomeStatements: viewModel.earningsIncomeStatements,
                            isLoading: viewModel.isEarningsLoading,
                            errorMessage: viewModel.stockEarningsMessage,
                            selectedTranscript: viewModel.selectedEarningsTranscript,
                            isTranscriptLoading: viewModel.isEarningsTranscriptLoading,
                            transcriptErrorMessage: viewModel.earningsTranscriptMessage,
                            onSelectTranscript: { event in
                                Task { await viewModel.loadEarningsTranscript(for: event) }
                            },
                            onDismissTranscript: {
                                viewModel.clearEarningsTranscript()
                            }
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            .maxContentWidth(regularSizeClass: ContentWidth.dense)
            .accessibilityIdentifier("stockDetailsScreen")
        }
        // One background, not two: `vigilScreenBackground` draws
        // MeshGradientBackground, which is itself a flat `pageBackground` fill.
        // The tint likewise comes from AppTintModifier at the root.
        .background(AppTheme.Colors.pageBackground.ignoresSafeArea())
        .refreshable {
            cadenceStore.invalidate()
            await viewModel.load(stockId: stockId, force: true)
            await viewModel.loadSupplementaryDataIfNeeded(for: selectedTab)
        }
    }

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .editPosition:
            if let stock = viewModel.details {
                EditStockPositionSheet(
                    stock: stock,
                    isSaving: viewModel.isSavingPosition,
                    isDeleting: viewModel.isDeletingPosition,
                    allocationImpactProvider: viewModel.allocationImpact(for:),
                    onCancel: dismissActiveSheet,
                    onSave: saveEditedPosition,
                    onDelete: deletePosition
                )
            }
        case .editValuation:
            EditStockValuationView(
                symbol: viewModel.details?.symbol ?? initialSymbol,
                existing: viewModel.valuation,
                onSave: saveValuation
            )
        case .sellPosition:
            if let stock = viewModel.details {
                SellStockSheet(
                    stock: stock,
                    isSelling: viewModel.isSellingPosition,
                    allocationImpactProvider: viewModel.allocationImpact(for:),
                    onCancel: dismissActiveSheet,
                    onSell: sellPosition
                )
            }
        case .editAnalysis:
            if let stock = viewModel.details {
                EditStockAnalysisSheet(stock: stock, onSave: saveAnalysis)
            }
        case .editDCF:
            EditDCFSheet(onSave: reloadAnalysisMetrics)
        }
    }

    private func loadStockDetails() async {
        await viewModel.load(stockId: stockId)
        // PostHog: Track stock detail screen view
        PostHogSDK.shared.capture("stock_detail_viewed", properties: [
            "symbol": initialSymbol,
            "stock_id": stockId,
        ])
    }

    private func loadSupplementaryData(for tab: StockDetailTab) async {
        await viewModel.loadSupplementaryDataIfNeeded(for: tab)
    }

    private func retryLoad() {
        Task { await viewModel.load(stockId: stockId, force: true) }
    }

    private func refreshQuoteIfActive() {
        guard scenePhase == .active else { return }
        Task { await viewModel.refreshQuote() }
    }

    private func dismissActiveSheet() {
        activeSheet = nil
    }

    private func presentEditValuation() {
        guard billingManager.isPro else {
            // PostHog: Track paywall shown from stock valuation
            PostHogSDK.shared.capture("paywall_viewed", properties: [
                "source": "stock_valuation",
                "symbol": initialSymbol,
            ])
            isPaywallPresented = true
            return
        }
        activeSheet = .editValuation
    }

    private func presentEditPosition() {
        activeSheet = .editPosition
    }

    private func presentSellPosition() {
        activeSheet = .sellPosition
    }

    private func presentEditAnalysis() {
        guard billingManager.isPro else {
            isPaywallPresented = true
            return
        }
        activeSheet = .editAnalysis
    }

    private func presentEditDCF() {
        guard billingManager.isPro else {
            isPaywallPresented = true
            return
        }
        activeSheet = .editDCF
    }

    private func saveEditedPosition(_ updated: StockResponse) async -> Bool {
        let ok = await viewModel.savePosition(updated)
        if ok {
            dismissActiveSheet()
        }
        return ok
    }

    private func deletePosition() async -> Bool {
        let ok = await viewModel.deletePosition()
        if ok {
            dismissActiveSheet()
            dismiss()
        }
        return ok
    }

    private func saveValuation(_ draft: StockValuationDraft) async -> String? {
        await viewModel.saveValuation(draft)
    }

    private func sellPosition(_ request: SellStockRequest) async -> String? {
        let outcome = await viewModel.sellPosition(request)
        if outcome.shouldDismiss {
            // PostHog: Track successful position sale. Ticker only — no quantities.
            PostHogSDK.shared.capture("position_sold", properties: [
                "symbol": viewModel.details?.symbol ?? initialSymbol,
            ])
            dismissActiveSheet()
            dismiss()
        }
        return outcome.errorMessage
    }

    private func saveAnalysis(_ analysis: String?) async -> String? {
        await viewModel.saveAnalysis(analysis)
    }

    private func reloadAnalysisMetrics() {
        viewModel.reloadAnalysisMetrics()
    }

    private func applyDCFToValuation(bearPrice: Double, basePrice: Double, bullPrice: Double) {
        let preset = DCFValuationPreset(bearPrice: bearPrice, basePrice: basePrice, bullPrice: bullPrice)

        if viewModel.valuation == nil {
            saveDCFValuation(preset)
        } else {
            pendingDCFValuation = preset
            isConfirmingDCFValuationApply = true
        }
    }

    private func applyPendingDCFValuation() {
        guard let pendingDCFValuation else { return }
        self.pendingDCFValuation = nil
        saveDCFValuation(pendingDCFValuation)
    }

    private func saveDCFValuation(_ preset: DCFValuationPreset) {
        Task { @MainActor in
            _ = await viewModel.applyDCFToValuation(
                bearPrice: preset.bearPrice,
                basePrice: preset.basePrice,
                bullPrice: preset.bullPrice
            )
        }
    }

    private var thesisPayload: StockSharePayload? {
        guard let details = viewModel.details else { return nil }
        let text = details.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? viewModel.valuation?.rationale?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return StockSharePayloadFormatter.thesis(
            symbol: details.symbol,
            thesis: text,
            details: details
        )
    }

    private var fundamentalsPayload: StockSharePayload? {
        guard let profile = viewModel.primaryComparisonProfile else { return nil }
        return StockSharePayloadFormatter.fundamentals(profile: profile)
    }

    private var priceTargetsPayload: StockSharePayload? {
        guard let details = viewModel.details, let valuation = viewModel.valuation else { return nil }
        return StockSharePayloadFormatter.priceTargets(
            symbol: details.symbol,
            valuation: valuation,
            currentPrice: viewModel.marketSnapshot?.currentPrice
        )
    }
}

private struct DCFValuationPreset {
    let bearPrice: Double
    let basePrice: Double
    let bullPrice: Double
}
