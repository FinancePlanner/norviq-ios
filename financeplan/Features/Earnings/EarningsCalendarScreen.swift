import Factory
import OSLog
import StockPlanShared
import SwiftUI

private let earningsCalendarLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
  category: "EarningsCalendar"
)

private enum EarningsDateFormatterCache {
  static let dateOnly: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }()

  static let monthKey: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM"
    return formatter
  }()
}

struct EarningsCalendarScreen: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dismiss) private var dismiss
  private var marketDataService: any MarketDataServicing { Container.shared.marketDataService() }

  @State private var selectedDate = Date()
  @State private var earnings: [EarningsEvent] = []
  @State private var upcomingEarnings: [EarningsEvent] = []
  @State private var isLoading = false
  @State private var isLoadingUpcoming = false
  @State private var errorToast: ToastData?
  @State private var selectedEvent: EarningsEvent?
  @State private var loadedMonthKeys: Set<String> = []

  private var isShowingLoadingState: Bool {
    isLoading && earnings.isEmpty && upcomingEarnings.isEmpty
  }

  var body: some View {
    NavigationStack {
      ZStack {
        if isShowingLoadingState {
          ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          earningsList
            .vigilListChrome()
            .refreshable {
              await refreshCalendar()
            }
        }
      }
      .vigilNavigationTitle("Earnings calendar")
      .vigilInlineNavigationBar()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
      }
    }
    .presentationDragIndicator(.visible)
    .sheet(item: $selectedEvent) { event in
      EarningsDetailView(event: event)
    }
    .task(id: selectedDate) {
      // Reload if we cross into a date we don't have cached in the current set
      await loadEarnings()
    }
    .task {
      await loadUpcomingEarnings()
    }
    .toastOverlay($errorToast)
  }

  private var earningsForSelectedDate: [EarningsEvent] {
    let dateString = formatISODateOnly(selectedDate)
    return earnings.filter { $0.date == dateString }
  }

  private var earningsList: some View {
    List {
      Section {
        VigilPageHeader(
          watch: .wealth,
          title: "Earnings calendar"
        )
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
        .listRowBackground(Color.clear)
      }

      upcomingSection
      calendarSection
      selectedDateSection
    }
  }

  @ViewBuilder
  private var upcomingSection: some View {
    if isLoadingUpcoming {
      ProgressView("Loading upcoming...")
        .frame(maxWidth: .infinity, alignment: .center)
        .listRowBackground(Color.clear)
    } else if !upcomingEarnings.isEmpty {
      Section("Upcoming in the Next 30 Days") {
        ForEach(upcomingEarnings.prefix(5)) { event in
          Button(action: { selectEvent(event) }) {
            EarningsRow(event: event)
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private var calendarSection: some View {
    Section {
      EarningsMarkedCalendar(
        selectedDate: $selectedDate,
        markedDates: Set(earnings.map { $0.date })
      )
      .frame(height: 380)
      .background(AppTheme.Colors.cardBackground(for: colorScheme))
      .clipShape(RoundedRectangle(cornerRadius: 16))
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    }
    .listRowInsets(EdgeInsets())
    .listRowBackground(Color.clear)
  }

  private var selectedDateSection: some View {
    Section("Earnings for \(selectedDate.formatted(date: .long, time: .omitted))") {
      if earningsForSelectedDate.isEmpty {
        ContentUnavailableView {
          Label("No Earnings Today", systemImage: "calendar.badge.exclamationmark")
        } description: {
          Text("No earnings releases found for the selected date.")
        }
        .listRowBackground(Color.clear)
      } else {
        ForEach(earningsForSelectedDate) { event in
          Button(action: { selectEvent(event) }) {
            EarningsRow(event: event)
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func refreshCalendar() async {
    loadedMonthKeys = []
    earnings = []
    upcomingEarnings = []
    await loadEarnings()
    await loadUpcomingEarnings()
  }

  private func selectEvent(_ event: EarningsEvent) {
    selectedEvent = event
  }

  private func loadEarnings() async {
    let calendar = Calendar.current
    guard let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: selectedDate)),
          let endOfMonth = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: startOfMonth) else {
      return
    }

    let monthKey = EarningsDateFormatterCache.monthKey.string(from: startOfMonth)
    guard !loadedMonthKeys.contains(monthKey) else { return }

    let from = formatISODateOnly(startOfMonth)
    let to = formatISODateOnly(endOfMonth)

    isLoading = true
    errorToast = nil

    do {
      let results = try await marketDataService.fetchEarningsCalendar(from: from, to: to)
      // Merge results to keep a local cache of this session's browsed months.
      let merged = (self.earnings + results).reduce(into: [String: EarningsEvent]()) { dict, event in
        dict[event.id] = event
      }.values
      self.earnings = Array(merged)
      loadedMonthKeys.insert(monthKey)
    } catch {
      self.errorToast = .error(error.localizedDescription)
    }
    isLoading = false
  }

  private func loadUpcomingEarnings() async {
    guard upcomingEarnings.isEmpty else { return }
    isLoadingUpcoming = true

    let from = formatISODateOnly(Date())
    let toDate = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()
    let to = formatISODateOnly(toDate)

    do {
      let results = try await marketDataService.fetchEarningsCalendar(from: from, to: to)
      // Sort by date soonest first
      self.upcomingEarnings = results.sorted(by: { $0.date < $1.date })
    } catch {
      earningsCalendarLogger.error("Upcoming earnings load failed: \(error.localizedDescription, privacy: .public)")
    }
    isLoadingUpcoming = false
  }

  private func formatISODateOnly(_ date: Date) -> String {
    EarningsDateFormatterCache.dateOnly.string(from: date)
  }
}

// MARK: - Marked Calendar Implementation

struct EarningsMarkedCalendar: UIViewRepresentable {
    @Binding var selectedDate: Date
    let markedDates: Set<String> // Format: YYYY-MM-DD

    func makeUIView(context: Context) -> UICalendarView {
        let calendarView = UICalendarView()
        calendarView.calendar = Calendar(identifier: .gregorian)
        calendarView.locale = .current
        calendarView.fontDesign = .rounded

        let dateSelection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        calendarView.selectionBehavior = dateSelection
        calendarView.delegate = context.coordinator

        return calendarView
    }

    func updateUIView(_ uiView: UICalendarView, context: Context) {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: selectedDate)
        if let selection = uiView.selectionBehavior as? UICalendarSelectionSingleDate {
            selection.setSelected(components, animated: true)
        }

        // Refresh decorations
        uiView.reloadDecorations(forDateComponents: Array(markedDates).compactMap { dateString -> DateComponents? in
            guard let date = EarningsDateFormatterCache.dateOnly.date(from: dateString) else { return nil }
            return Calendar.current.dateComponents([.year, .month, .day], from: date)
        }, animated: true)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        nonisolated deinit {}

        var parent: EarningsMarkedCalendar

        init(_ parent: EarningsMarkedCalendar) {
            self.parent = parent
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            guard let date = dateComponents?.date else { return }
            parent.selectedDate = date
        }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let date = dateComponents.date else { return nil }
            let dateString = EarningsDateFormatterCache.dateOnly.string(from: date)

            if parent.markedDates.contains(dateString) {
                // Use a star symbol for better visibility as requested
                return .image(UIImage(systemName: "star.fill"), color: .systemOrange, size: .medium)
            }
            return nil
        }
    }
}

// MARK: - Detail View

struct EarningsDetailView: View {
    let event: EarningsEvent
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @InjectedObservable(\Container.billingManager) private var billingManager
    @InjectedObservable(\Container.earningsAudioPlayer) private var audioPlayer
    @State private var transcript: EarningsTranscript?
    @State private var isTranscriptLoading = false
    @State private var transcriptMessage: String?
    @State private var incomeStatements: [IncomeStatementResponse] = []
    @State private var isIncomeStatementLoading = false

    private var marketDataService: any MarketDataServicing {
        Container.shared.marketDataService()
    }

    private var canAccessTranscript: Bool {
        billingManager.isPro || billingManager.isFeatureAvailable("earnings_text")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    VStack(spacing: 8) {
                        Text(event.symbol)
                            .typography(.hero, weight: .bold)
                        Text(event.date)
                            .typography(.label)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 20)

                    // Financials Grid
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        DetailMetricCard(title: "EPS Actual", value: event.epsActual?.formatted() ?? "—", tint: .blue)
                        DetailMetricCard(title: "EPS Estimated", value: event.epsEstimated?.formatted() ?? "—", tint: .gray)
                        DetailMetricCard(title: "Revenue Actual", value: event.revenueActual?.formatted(.number.notation(.compactName)) ?? "—", tint: AppTheme.Colors.gain)
                        DetailMetricCard(title: "Revenue Estimated", value: event.revenueEstimated?.formatted(.number.notation(.compactName)) ?? "—", tint: .gray)
                    }
                    .padding(.horizontal)

                    EarningsFlowVisualizer(
                        symbol: event.symbol,
                        statements: incomeStatements,
                        isLoading: isIncomeStatementLoading
                    )
                    .padding(.horizontal)

                    // Transcript teaser / access (teaser model: list free, transcript Pro)
                    if event.hasTranscript == true {
                        transcriptSection
                    }

                    // Metadata
                    if let lastUpdated = event.lastUpdated {
                        Text("Data last updated: \(lastUpdated)")
                            .typography(.nano)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Earnings Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .background(AppTheme.Colors.pageBackground(for: colorScheme).ignoresSafeArea())
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
        .task {
            await loadIncomeStatements()
        }
    }

    @ViewBuilder
    private var transcriptSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transcript")
                .typography(.label, weight: .bold)

            if !canAccessTranscript {
                ProGateView(billingManager: billingManager) {
                    Color.clear.frame(height: 60)
                }
            } else if isTranscriptLoading {
                ProgressView("Loading transcript…")
            } else if let transcript {
                VStack(alignment: .leading, spacing: 8) {
                    Text(transcript.content)
                        .typography(.small)
                        .lineLimit(8)
                        .textSelection(.enabled)

                    Button {
                        audioPlayer.toggle(transcript)
                    } label: {
                        Label(
                            audioPlayer.isPlaying(transcript) ? "Pause audio" : "Listen (TTS)",
                            systemImage: audioPlayer.isPlaying(transcript) ? "pause.circle.fill" : "play.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if let transcriptMessage {
                Text(transcriptMessage)
                    .typography(.small)
                    .foregroundStyle(.secondary)
            } else {
                Button("Load transcript & listen") {
                    Task { await loadTranscript() }
                }
            }
        }
        .padding()
        .appCardSurface(cornerRadius: AppTheme.Radius.card)
        .padding(.horizontal)
    }

    private func loadTranscript() async {
        guard canAccessTranscript else { return }
        isTranscriptLoading = true
        transcriptMessage = nil
        defer { isTranscriptLoading = false }

        do {
            transcript = try await marketDataService.fetchStockEarningsTranscript(symbol: event.symbol, date: event.date)
        } catch {
            transcriptMessage = error.localizedDescription
        }
    }

    private func loadIncomeStatements() async {
        guard incomeStatements.isEmpty else { return }
        isIncomeStatementLoading = true
        defer { isIncomeStatementLoading = false }

        do {
            incomeStatements = try await marketDataService.fetchIncomeStatement(symbol: event.symbol, limit: 4, period: "quarter")
        } catch {
            incomeStatements = []
        }
    }
}

private struct DetailMetricCard: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .typography(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Text(value)
                .typography(.title, weight: .bold)
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(tint.opacity(0.1), in: .rect(cornerRadius: AppTheme.Radius.card))
        .appCardSurface(cornerRadius: AppTheme.Radius.card)
    }
}

struct EarningsRow: View {
  let event: EarningsEvent
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(event.symbol)
          .typography(.headline, weight: .bold)
        Spacer()
        Text(event.date)
          .typography(.nano)
          .foregroundStyle(.secondary)
      }

      HStack(spacing: 12) {
        EarningsMetricPill(
          title: "EPS Actual",
          value: event.epsActual?.formatted(.number.precision(.fractionLength(2))) ?? "--",
          tint: .blue
        )
        EarningsMetricPill(
          title: "EPS Estimated",
          value: event.epsEstimated?.formatted(.number.precision(.fractionLength(2))) ?? "--",
          tint: .gray
        )
      }

      HStack(spacing: 12) {
        EarningsMetricPill(
          title: "Revenue Actual",
          value: event.revenueActual?.formatted(.number.notation(.compactName)) ?? "--",
          tint: AppTheme.Colors.success
        )
        EarningsMetricPill(
          title: "Revenue Estimated",
          value: event.revenueEstimated?.formatted(.number.notation(.compactName)) ?? "--",
          tint: .gray
        )
      }
    }
    .padding(.vertical, 8)
  }
}

struct EarningsMetricPill: View {
  let title: String
  let value: String
  let tint: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .typography(.nano)
        .foregroundStyle(.secondary)
      Text(value)
        .typography(.small, weight: .semibold)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(tint.opacity(0.1), in: .rect(cornerRadius: AppTheme.Radius.control))
    .appCardSurface(cornerRadius: AppTheme.Radius.control)
  }
}
