import Factory
import PhotosUI
import StockPlanShared
import SwiftUI

struct PersistentAssistantView: View {
    /// Prefills the composer without sending.
    ///
    /// Used by the per-screen summary sheets' "Continue in Q". Never
    /// auto-sent: the reader decides whether to ask, and a send would also
    /// write into the conversation a linked Telegram chat shares, growing that
    /// scrollback with a message nobody typed. The web app's `seed` query
    /// parameter behaves the same way.
    let seed: String?
    /// Conversation to open on, from a push tap or deep link. Falls back to the
    /// most recent conversation when nil or when it cannot be loaded.
    let conversationID: String?

    init(seed: String? = nil, conversationID: String? = nil) {
        self.seed = seed
        self.conversationID = conversationID
    }

    private let pushCoordinator = Container.shared.pushNotificationsCoordinator()
    @State private var presenceToken = UUID()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewModel = PersistentAssistantViewModel()
    @State private var showsConversations = false
    @State private var showsPreferences = false
    @FocusState private var isComposerFocused: Bool
    @InjectedObservable(\.billingManager) private var billingManager
    @InjectedObservable(\.aiConsentStore) private var aiConsent

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.activeConversation == nil {
                    ProgressView("Preparing your assistant…")
                } else {
                    conversationBody
                }
            }
            .safeAreaInset(edge: .bottom) { composer }
            .aiConsentGate("Q, your assistant")
            .vigilScreenBackground()
            // The Muse header pill names the agent; a second title would compete with it.
            .vigilNavigationTitle("")
            .vigilInlineNavigationBar()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink(value: SavedPositionMemosRoute()) { Image(systemName: "bookmark") }
                        .accessibilityLabel("Saved memos")
                    Button { showsPreferences = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Assistant settings")
                }
            }
            .navigationDestination(for: PositionMemoRoute.self) { route in
                PositionMemoReaderView(id: route.id, service: viewModel.memoService) { id, bookmarked in
                    viewModel.memoChanged(id: id, bookmarked: bookmarked)
                }
            }
            .navigationDestination(for: SavedPositionMemosRoute.self) { _ in
                SavedPositionMemosView(service: viewModel.memoService) { id, bookmarked in
                    viewModel.memoChanged(id: id, bookmarked: bookmarked)
                }
            }
            // Re-runs when AI sharing is allowed from the gate; nothing is
            // fetched while it is off.
            .task(id: aiConsent.allowsAI) {
                guard aiConsent.allowsAI else { return }
                await viewModel.load(preferredConversationID: conversationID)
                // After `load`, which selects or creates the conversation and
                // would otherwise clear the field.
                if let seed, viewModel.draft.isEmpty {
                    viewModel.draft = seed
                }
            }
            // Lets a push for this thread refresh it instead of bannering, and a
            // tap on another thread switch it here instead of stacking a sheet.
            .onChange(of: viewModel.activeConversation?.id, initial: true) { _, id in
                pushCoordinator.assistantPresenceChanged(token: presenceToken, conversationID: id)
            }
            .onDisappear { pushCoordinator.assistantDidDisappear(token: presenceToken) }
            .onReceive(pushCoordinator.assistantCommands) { command in
                Task { await viewModel.handle(command) }
            }
            .sheet(isPresented: $showsConversations) { conversationsSheet }
            .sheet(isPresented: $showsPreferences) { preferencesSheet }
            // Full Q opens from places outside HomeScreen, so it hosts its own.
            .sheet(isPresented: $viewModel.isPaywallRequested) { PaywallView(billingManager: billingManager) }
            .alert("Q", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.clearMessage() } }
            )) { Button("OK", role: .cancel) { viewModel.clearMessage() } } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
    }

    private var conversationBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    if let usage = viewModel.usage { usageCaption(usage) }
                    if !viewModel.tips.isEmpty { tipsSection }
                    if viewModel.activeConversation?.messages.isEmpty ?? true,
                       viewModel.pendingActions.isEmpty,
                       !viewModel.isSending {
                        idleState
                    }
                    if let messages = viewModel.activeConversation?.messages {
                        ForEach(messages, id: \.id) { message in
                            VStack(spacing: 8) {
                                VStack(spacing: 4) {
                                    if let caption = MuseMessageCaption.text(for: message) {
                                        MuseProactiveCaption(text: caption)
                                    }
                                    MuseChatBubble(text: message.content, isUser: message.role == .user)
                                }
                                if let chart = message.chart {
                                    AssistantChartCard(chart: chart).padding(.horizontal, 16)
                                }
                                if let card = viewModel.memoCards[message.id] {
                                    PositionMemoCardView(
                                        card: card,
                                        isSaving: viewModel.memoBookmarkInFlight.contains(card.id)
                                    ) {
                                        Task { await viewModel.toggleBookmark(messageID: message.id) }
                                    }
                                }
                            }
                            .id(message.id)
                        }
                    }
                    ForEach(viewModel.pendingActions, id: \.id) { action in pendingActionCard(action).id(action.id) }
                    if viewModel.isSending {
                        MuseChatBubble(isUser: false) { ProgressView().controlSize(.small) }
                            .accessibilityLabel("Thinking")
                    }
                }
                .padding(.vertical, 16)
            }
            // The review cards' number pads have no return key.
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                MuseChatHeader(
                    status: viewModel.agentState.status,
                    phase: viewModel.agentState.phase,
                    onLeading: { showsConversations = true },
                    onNewChat: { Task { await viewModel.newConversation() } }
                )
            }
            .background(AppTheme.Colors.pageBackground(for: scheme))
            .vigilScreenBackground()
            .onChange(of: viewModel.activeConversation?.messages.count) {
                guard let id = viewModel.activeConversation?.messages.last?.id else { return }
                if reduceMotion {
                    proxy.scrollTo(id, anchor: .bottom)
                } else {
                    withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private var idleState: some View {
        VStack(spacing: 12) {
            Text("Ask Q about your positions.")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Add an expense, review your spending, or look up a stock.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            AssistantSuggestionChips { message in
                viewModel.draft = message
                Task { await viewModel.send() }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .padding(.horizontal, 24)
    }

    /// Remaining free requests, formerly in the status card. The Muse header's
    /// status line is reserved for the agent's state, so usage moves here.
    private func usageCaption(_ usage: AIAssistantUsageResponse) -> some View {
        Text(usage.isPro ? "Pro · unlimited" : "\(usage.remaining ?? 0) requests left this month")
            .font(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity)
    }

    private var tipsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NEEDS ATTENTION").font(.caption2.weight(.medium)).tracking(1.5).foregroundStyle(.secondary)
            ForEach(viewModel.tips, id: \.id) { tip in
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text(tip.title).font(.subheadline.weight(.semibold)); Spacer(); Button { Task { await viewModel.dismiss(tip) } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary) }
                    Text(tip.body).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(16).background(AppTheme.Colors.cardBackground, in: .rect(cornerRadius: AppTheme.Radius.card))
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func pendingActionCard(_ action: AIPendingActionResponse) -> some View {
        let isBusy = viewModel.activeActionID == action.id
        if let task = viewModel.standingTask(for: action) {
            MuseStandingTaskCard(
                task: task,
                outcome: viewModel.standingTaskOutcomes[action.id],
                isBusy: isBusy,
                onConfirm: { Task { await viewModel.confirm(action) } },
                onNotNow: { Task { await viewModel.cancel(action) } }
            )
        } else if let review = viewModel.tradesReviews[action.id] {
            AssistantTradesCard(
                review: Binding(
                    get: { viewModel.tradesReviews[action.id] ?? review },
                    set: { viewModel.updateTradesReview($0) }
                ),
                lists: viewModel.portfolioLists,
                isBusy: isBusy,
                onSave: { Task { await viewModel.confirmTrades(action) } },
                onCancel: { Task { await viewModel.cancel(action) } },
                onReloadLists: { Task { await viewModel.loadPortfolioListsIfNeeded() } }
            )
            // A failed lists load is tried again whenever a card shows.
            .task(id: action.id) { await viewModel.loadPortfolioListsIfNeeded() }
        } else if let review = viewModel.holdingsReviews[action.id] {
            AssistantHoldingsCard(
                review: Binding(
                    get: { viewModel.holdingsReviews[action.id] ?? review },
                    set: { viewModel.updateHoldingsReview($0) }
                ),
                isBusy: isBusy,
                onSave: { Task { await viewModel.confirmHoldings(action) } },
                onCancel: { Task { await viewModel.cancel(action) } },
                onReplaceChanged: { on in Task { await viewModel.setReplaceExisting(on, for: action) } }
            )
        } else {
            AssistantPendingActionCard(
                action: action,
                isBusy: isBusy,
                onConfirm: { Task { await viewModel.confirm(action) } },
                onCancel: { Task { await viewModel.cancel(action) } }
            )
        }
    }

    /// Whether the "+" shows: the backend allows images or documents.
    private var canAttach: Bool { viewModel.imagesEnabled || viewModel.documentsEnabled }

    private var composer: some View {
        @Bindable var viewModel = viewModel
        return VStack(spacing: 0) {
            AssistantCommandSuggestionList(draft: viewModel.draft) { command in
                viewModel.draft = command.argumentHint == nil ? command.trigger : command.trigger + " "
            }
            AssistantAttachmentStrip(
                attachments: viewModel.attachments,
                preparingCount: viewModel.preparingAttachmentCount,
                notice: viewModel.attachmentNotice,
                onRemove: { viewModel.removeAttachment(id: $0) }
            )
            HStack(alignment: .bottom, spacing: 8) {
                if canAttach {
                    AssistantAttachMenu(
                        imagesEnabled: viewModel.imagesEnabled,
                        documentsEnabled: viewModel.documentsEnabled,
                        room: viewModel.attachmentRoom,
                        isDisabled: viewModel.isSending,
                        onPhotos: { viewModel.pickedItems = $0 },
                        onCamera: { data in Task { await viewModel.addAttachments([{ data }]) } },
                        onFiles: { urls in Task { await viewModel.addFiles(urls) } }
                    )
                }
                TextField("Ask about your finances", text: $viewModel.draft, axis: .vertical)
                    .focused($isComposerFocused)
                    .onChange(of: isComposerFocused) { _, focused in viewModel.composerFocusChanged(focused) }
                    .lineLimit(1...5).textFieldStyle(.plain)
                    .foregroundStyle(AppTheme.Colors.foreground)
                    .submitLabel(.send).onSubmit { Task { await viewModel.send() } }
                    .padding(.vertical, 8)
                Button { Task { await viewModel.send() } } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                    .foregroundStyle(AppTheme.Colors.tint)
                    .disabled(!viewModel.canSend)
                    .accessibilityLabel("Send")
            }
            .padding(.leading, canAttach ? 6 : 16).padding(.trailing, 6).padding(.vertical, 4)
            .background(AppTheme.Colors.tintSoft, in: .rect(cornerRadius: 24))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(AppTheme.Colors.pageBackground)
        }
    }

    private var conversationsSheet: some View {
        NavigationStack {
            List {
                ForEach(viewModel.conversations, id: \.id) { conversation in
                    Button { Task { await viewModel.select(id: conversation.id); showsConversations = false } } label: {
                        VStack(alignment: .leading, spacing: 4) { Text(conversation.title); Text(conversation.updatedAt).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Conversations")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { Task { await viewModel.newConversation(); showsConversations = false } } label: { Label("New", systemImage: "square.and.pencil") } } }
        }
        .presentationDetents([.medium, .large])
    }

    /// Revoke (or re-allow) AI data sharing. Hidden while the consent state is
    /// unknown, e.g. before the backend serves it.
    @ViewBuilder
    private var aiDataSharingSection: some View {
        if aiConsent.status != .unknown {
            Section {
                Toggle("Share data with AI providers", isOn: Binding(
                    get: { aiConsent.isConsented },
                    set: { allow in Task { if allow { await aiConsent.allow() } else { await aiConsent.revoke() } } }
                ))
                .disabled(aiConsent.isSaving)
                Link("How AI uses your data", destination: Constants.Norviq.aiPrivacyUrl)
                    .font(.footnote)
            } header: {
                Text("AI data sharing")
            } footer: {
                if let error = aiConsent.errorMessage {
                    Text(error).foregroundStyle(AppTheme.Colors.danger)
                } else if !aiConsent.isConsented {
                    Text("Off: Q, AI summaries, insights, receipt-photo and screenshot reading stay disabled.")
                }
            }
        }
    }

    private var preferencesSheet: some View {
        NavigationStack {
            Form {
                Section("Proactive guidance") {
                    Toggle("Daily meaningful tips", isOn: Binding(
                        get: { viewModel.preferences?.proactiveTipsEnabled ?? false },
                        set: { value in Task { await viewModel.updatePreferences(proactiveTipsEnabled: value) } }
                    ))
                    Toggle("Push notifications", isOn: Binding(
                        get: { viewModel.preferences?.pushEnabled ?? false },
                        set: { value in Task { await viewModel.updatePreferences(pushEnabled: value) } }
                    ))
                }
                aiDataSharingSection
                Section { Text("Q sends your messages and the financial context it needs (portfolio, spending, budgets) to Anthropic and OpenRouter to write replies. An image or document (PDF or CSV) you attach to Q is sent only for that one message, to Anthropic and OpenRouter (or to your own provider if you connected a working key of your own). Norviq does not store the file. What Q reads from it, such as its reply or trades you save, is kept like any other message. Your data is not used to train models by Norviq's providers; your name and email are not sent, unless they are visible in an image or document you attach or import. Conversations are encrypted and retained for 30 days.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Assistant settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsPreferences = false } } }
        }
        .presentationDetents([.medium, .large])
    }
}
