import Foundation

public enum AIAssistantRole: String, Codable, Sendable { case user, assistant, tool }
public enum AIActionStatus: String, Codable, Sendable { case pending, confirmed, completed, cancelled, expired, failed }

public struct AIConversationSummaryResponse: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let lastMessagePreview: String?
    public let createdAt: String
    public let updatedAt: String
    public init(id: String, title: String, lastMessagePreview: String?, createdAt: String, updatedAt: String) {
        self.id = id; self.title = title; self.lastMessagePreview = lastMessagePreview
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

/// Why an assistant message exists. `reply` answers something the user sent;
/// `proactive` was posted by the server on its own (a standing task, a daily
/// tip) and is rendered with a caption from `sourceLabel`.
public enum AIMessageOrigin: String, Codable, Sendable {
    case reply
    case proactive
}

public struct AIMessageResponse: Codable, Sendable, Equatable {
    public let id: String
    public let conversationId: String
    public let role: AIAssistantRole
    public let content: String
    public let createdAt: String
    /// Absent on servers older than 5.12.0 and on user messages; clients treat
    /// a missing value as `reply`.
    public let origin: AIMessageOrigin?
    /// Caption shown above a proactive bubble, e.g. "Standing task", "Daily tip".
    public let sourceLabel: String?
    /// A chart that goes with the text. The text never depends on it.
    public let chart: AIAssistantChart?

    public init(
        id: String,
        conversationId: String,
        role: AIAssistantRole,
        content: String,
        createdAt: String,
        origin: AIMessageOrigin? = nil,
        sourceLabel: String? = nil,
        chart: AIAssistantChart? = nil
    ) {
        self.id = id; self.conversationId = conversationId; self.role = role
        self.content = content; self.createdAt = createdAt
        self.origin = origin; self.sourceLabel = sourceLabel
        self.chart = chart
    }

    private enum CodingKeys: String, CodingKey {
        case id, conversationId, role, content, createdAt, origin, sourceLabel, chart
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        conversationId = try container.decode(String.self, forKey: .conversationId)
        role = try container.decode(AIAssistantRole.self, forKey: .role)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        // Lenient: an origin this client does not know yet reads as absent
        // rather than failing the whole conversation.
        origin = (try? container.decodeIfPresent(String.self, forKey: .origin)).flatMap(AIMessageOrigin.init(rawValue:))
        sourceLabel = try container.decodeIfPresent(String.self, forKey: .sourceLabel)
        chart = container.decodeAssistantChart(forKey: .chart)
    }
}

public struct AIConversationResponse: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let messages: [AIMessageResponse]
    public let createdAt: String
    public let updatedAt: String
    public init(id: String, title: String, messages: [AIMessageResponse], createdAt: String, updatedAt: String) {
        self.id = id; self.title = title; self.messages = messages
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct AIAssistantPreferencesResponse: Codable, Sendable, Equatable {
    public let proactiveTipsEnabled: Bool
    public let pushEnabled: Bool
    public let timezone: String
    /// Whether a turn may attach images. A backend from before images leaves it
    /// out, and absent means no. Clients never send it, so it is nil on the way up.
    public let imagesEnabled: Bool?
    /// The same for PDFs and CSVs: absent means no, and clients never send it.
    public let documentsEnabled: Bool?
    public init(proactiveTipsEnabled: Bool, pushEnabled: Bool, timezone: String, imagesEnabled: Bool? = nil, documentsEnabled: Bool? = nil) {
        self.proactiveTipsEnabled = proactiveTipsEnabled; self.pushEnabled = pushEnabled; self.timezone = timezone
        self.imagesEnabled = imagesEnabled
        self.documentsEnabled = documentsEnabled
    }
}

public struct AIAssistantUsageResponse: Codable, Sendable, Equatable {
    public let month: String
    public let used: Int
    public let limit: Int?
    public let remaining: Int?
    public let isPro: Bool
    public init(month: String, used: Int, limit: Int?, remaining: Int?, isPro: Bool) {
        self.month = month; self.used = used; self.limit = limit; self.remaining = remaining; self.isPro = isPro
    }
}

public struct AITipResponse: Codable, Sendable, Equatable {
    public let id: String
    public let kind: String
    public let title: String
    public let body: String
    public let importance: Int
    public let actionPath: String?
    public let createdAt: String
    public let expiresAt: String
    public init(
        id: String,
        kind: String,
        title: String,
        body: String,
        importance: Int,
        actionPath: String?,
        createdAt: String,
        expiresAt: String
    ) {
        self.id = id; self.kind = kind; self.title = title; self.body = body; self.importance = importance
        self.actionPath = actionPath; self.createdAt = createdAt; self.expiresAt = expiresAt
    }
}

public struct AIPendingActionResponse: Codable, Sendable, Equatable {
    public let id: String
    public let conversationId: String?
    public let toolName: String
    public let summary: String
    public let arguments: String
    public let status: AIActionStatus
    public let expiresAt: String
    public let createdAt: String
    public init(
        id: String,
        conversationId: String?,
        toolName: String,
        summary: String,
        arguments: String,
        status: AIActionStatus,
        expiresAt: String,
        createdAt: String
    ) {
        self.id = id; self.conversationId = conversationId; self.toolName = toolName
        self.summary = summary; self.arguments = arguments; self.status = status
        self.expiresAt = expiresAt; self.createdAt = createdAt
    }
}

/// A standing task the assistant offers to create. Travels with a pending
/// action whose `toolName` is `create_watch`; confirming that action (the
/// existing confirm/cancel routes) creates the watch.
public struct AIWatchProposalResponse: Codable, Sendable, Equatable {
    public let title: String
    /// Human schedule, e.g. "Every day at 8:00" or "Every hour".
    public let scheduleHuman: String
    public let intervalMinutes: Int
    /// What the assistant will check on each run.
    public let spec: String

    public init(title: String, scheduleHuman: String, intervalMinutes: Int, spec: String) {
        self.title = title; self.scheduleHuman = scheduleHuman
        self.intervalMinutes = intervalMinutes; self.spec = spec
    }
}

public enum AIAssistantTurnKind: String, Codable, Sendable {
    case message
    case confirmationRequired = "confirmation_required"
}

public struct AIAssistantTurnResponse: Codable, Sendable, Equatable {
    public let kind: AIAssistantTurnKind
    public let conversationId: String
    public let message: AIMessageResponse
    public let pendingAction: AIPendingActionResponse?
    /// Present when this turn wrote a position memo. The message text stays a one-line card.
    public let memo: PositionMemoCard?
    /// Present when the turn proposes a standing task. `pendingAction` is then
    /// the `create_watch` action to confirm or cancel.
    public let watchProposal: AIWatchProposalResponse?
    /// The same chart as `message.chart`, which is the one to show: the turn is gone after a reload.
    public let chart: AIAssistantChart?

    public init(
        kind: AIAssistantTurnKind,
        conversationId: String,
        message: AIMessageResponse,
        pendingAction: AIPendingActionResponse?,
        memo: PositionMemoCard? = nil,
        watchProposal: AIWatchProposalResponse? = nil,
        chart: AIAssistantChart? = nil
    ) {
        self.kind = kind
        self.conversationId = conversationId
        self.message = message
        self.pendingAction = pendingAction
        self.memo = memo
        self.watchProposal = watchProposal
        self.chart = chart
    }

    private enum CodingKeys: String, CodingKey {
        case kind, conversationId, message, pendingAction, memo, watchProposal, chart
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(AIAssistantTurnKind.self, forKey: .kind)
        conversationId = try container.decode(String.self, forKey: .conversationId)
        message = try container.decode(AIMessageResponse.self, forKey: .message)
        pendingAction = try container.decodeIfPresent(AIPendingActionResponse.self, forKey: .pendingAction)
        memo = try container.decodeIfPresent(PositionMemoCard.self, forKey: .memo)
        watchProposal = try container.decodeIfPresent(AIWatchProposalResponse.self, forKey: .watchProposal)
        chart = container.decodeAssistantChart(forKey: .chart)
    }
}

// MARK: - Charts

/// A chart Q attaches to a reply. Every number in it comes from the server's
/// market data, and every string is shown as it is.
public struct AIAssistantChart: Codable, Sendable, Equatable {
    public let version: Int
    public let id: String
    public let title: String
    public let subtitle: String?
    public let periodLabel: String
    public let source: String
    public let footnote: String?
    public let panels: [AIAssistantChartPanel]

    public init(
        version: Int = 1,
        id: String,
        title: String,
        subtitle: String? = nil,
        periodLabel: String,
        source: String,
        footnote: String? = nil,
        panels: [AIAssistantChartPanel]
    ) {
        self.version = version; self.id = id; self.title = title; self.subtitle = subtitle
        self.periodLabel = periodLabel; self.source = source; self.footnote = footnote
        self.panels = panels
    }
}

/// One metric for one or more companies.
public struct AIAssistantChartPanel: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case line, area, bar

        /// A kind this client does not know is drawn as a line.
        public init(from decoder: any Decoder) throws {
            self = try Self(rawValue: decoder.singleValueContainer().decode(String.self)) ?? .line
        }
    }

    public enum Format: String, Codable, Sendable {
        case currency, percent, ratio, perShare, shares
        /// A format this client does not know: a plain number.
        case other

        public init(from decoder: any Decoder) throws {
            self = try Self(rawValue: decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    public let title: String
    public let kind: Kind
    public let format: Format
    /// The currency of the values. Absent when there is none, or when the companies report in different ones.
    public let currency: String?
    /// The large figure of a panel with one series.
    public let headline: AIAssistantChartHeadline?
    public let periods: [String]
    public let series: [AIAssistantChartSeries]

    public init(
        title: String,
        kind: Kind,
        format: Format,
        currency: String? = nil,
        headline: AIAssistantChartHeadline? = nil,
        periods: [String],
        series: [AIAssistantChartSeries]
    ) {
        self.title = title; self.kind = kind; self.format = format; self.currency = currency
        self.headline = headline; self.periods = periods; self.series = series
    }
}

public struct AIAssistantChartHeadline: Codable, Sendable, Equatable {
    public let value: Double
    public let caption: String

    public init(value: Double, caption: String) {
        self.value = value; self.caption = caption
    }
}

/// One company's values in the order of the panel's `periods`. Nil is a gap,
/// never zero. Percent values are fractions. The server sends as many values as
/// periods, but nothing here enforces it: pair them with `zip`.
public struct AIAssistantChartSeries: Codable, Sendable, Equatable {
    public let symbol: String
    public let label: String
    /// The last reported value.
    public let latest: Double?
    public let values: [Double?]

    public init(symbol: String, label: String, latest: Double? = nil, values: [Double?]) {
        self.symbol = symbol; self.label = label; self.latest = latest; self.values = values
    }
}

private extension KeyedDecodingContainer {
    /// Nil for a chart that is absent, malformed, of another version or empty:
    /// the reply it came with must decode all the same.
    func decodeAssistantChart(forKey key: Key) -> AIAssistantChart? {
        guard let chart = try? decodeIfPresent(AIAssistantChart.self, forKey: key),
              chart.version == 1, !chart.panels.isEmpty
        else { return nil }
        return chart
    }
}

public struct AIConfirmedActionResponse: Codable, Sendable, Equatable {
    public let actionId: String
    public let status: AIActionStatus
    public let resultId: String?
    public let message: String

    public init(actionId: String, status: AIActionStatus, resultId: String?, message: String) {
        self.actionId = actionId
        self.status = status
        self.resultId = resultId
        self.message = message
    }
}

// MARK: - Trades read from a screenshot (record_trades)

/// A row warning from the backend's preview. A blocking issue such as
/// `already_recorded` means the row cannot be saved as it is.
public struct AITradeIssue: Codable, Sendable, Equatable {
    public let code: String
    public let message: String
    public let blocking: Bool

    public init(code: String, message: String, blocking: Bool) {
        self.code = code; self.message = message; self.blocking = blocking
    }

    private enum CodingKeys: String, CodingKey { case code, message, blocking }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
        blocking = try container.decodeIfPresent(Bool.self, forKey: .blocking) ?? false
    }
}

/// One trade as the model read it, with the preview's issues. `currency`,
/// `fees` and `confidence` may be absent or null; a missing confidence is
/// never high confidence.
public struct AIProposedTrade: Codable, Sendable, Equatable {
    public let symbol: String
    /// `buy` or `sell`.
    public let side: String
    public let quantity: Double
    public let price: Double
    /// `YYYY-MM-DD`, as read. It may not be a real date; the card says so.
    public let tradeDate: String
    public let currency: String?
    public let fees: Double?
    public let confidence: Double?
    public let issues: [AITradeIssue]

    public init(
        symbol: String,
        side: String,
        quantity: Double,
        price: Double,
        tradeDate: String,
        currency: String? = nil,
        fees: Double? = nil,
        confidence: Double? = nil,
        issues: [AITradeIssue] = []
    ) {
        self.symbol = symbol; self.side = side; self.quantity = quantity; self.price = price
        self.tradeDate = tradeDate; self.currency = currency; self.fees = fees
        self.confidence = confidence; self.issues = issues
    }

    private enum CodingKeys: String, CodingKey {
        case symbol, side, quantity, price, currency, fees, confidence, issues
        case tradeDate = "trade_date"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        side = try container.decode(String.self, forKey: .side)
        guard side == "buy" || side == "sell" else {
            throw DecodingError.dataCorruptedError(forKey: .side, in: container, debugDescription: "side is \(side)")
        }
        quantity = try container.decode(Double.self, forKey: .quantity)
        price = try container.decode(Double.self, forKey: .price)
        tradeDate = try container.decode(String.self, forKey: .tradeDate)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        fees = try container.decodeIfPresent(Double.self, forKey: .fees)
        confidence = try container.decodeIfPresent(Double.self, forKey: .confidence)
        issues = try container.decodeIfPresent([AITradeIssue].self, forKey: .issues) ?? []
    }
}

/// The stored `arguments` of a `record_trades` pending action: the trades
/// card. The keys are snake case on the wire (`proposedTrades` in the
/// backend's `assistant/trades.go`); read it with `decode(arguments:)`.
public struct TradesProposalDTO: Codable, Sendable, Equatable {
    public let portfolioListId: String
    /// Rows left out of the card: options, shorts, dividends or fees.
    public let skippedRows: Int
    public let baseCurrency: String
    /// The proposed portfolio syncs from IBKR, which would overwrite saved trades.
    public let synced: Bool
    public let trades: [AIProposedTrade]

    public init(portfolioListId: String, skippedRows: Int, baseCurrency: String, synced: Bool, trades: [AIProposedTrade]) {
        self.portfolioListId = portfolioListId; self.skippedRows = skippedRows
        self.baseCurrency = baseCurrency; self.synced = synced; self.trades = trades
    }

    private enum CodingKeys: String, CodingKey {
        case synced, trades
        case portfolioListId = "portfolio_list_id"
        case skippedRows = "skipped_rows"
        case baseCurrency = "base_currency"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        portfolioListId = try container.decode(String.self, forKey: .portfolioListId)
        let skipped = try container.decodeIfPresent(Double.self, forKey: .skippedRows) ?? 0
        skippedRows = skipped > 0 && skipped.isFinite ? Int(skipped.rounded(.down)) : 0
        baseCurrency = try container.decodeIfPresent(String.self, forKey: .baseCurrency) ?? ""
        synced = try container.decodeIfPresent(Bool.self, forKey: .synced) ?? false
        trades = try container.decode([AIProposedTrade].self, forKey: .trades)
    }

    /// The card in a pending action's `arguments`, or nil when they cannot be
    /// read or hold no trades; the client then shows its plain card. Uses a
    /// plain decoder: the shared one's snake-case conversion would miss these keys.
    public static func decode(arguments: String) -> TradesProposalDTO? {
        guard let proposal = try? JSONDecoder().decode(TradesProposalDTO.self, from: Data(arguments.utf8)),
              !proposal.trades.isEmpty
        else { return nil }
        return proposal
    }
}

/// One reviewed row of the confirm body. A nil currency or fees is left out.
public struct AIReviewedTrade: Codable, Sendable, Equatable {
    public let symbol: String
    public let side: String
    public let quantity: Double
    public let price: Double
    public let tradeDate: String
    public let currency: String?
    public let fees: Double?

    public init(symbol: String, side: String, quantity: Double, price: Double, tradeDate: String, currency: String? = nil, fees: Double? = nil) {
        self.symbol = symbol; self.side = side; self.quantity = quantity; self.price = price
        self.tradeDate = tradeDate; self.currency = currency; self.fees = fees
    }
}

/// `POST /v1/ai/assistant/actions/:id/confirm` for `record_trades`: only the
/// rows the user kept, as they stand on the card. The keys are camel case;
/// encode with a plain encoder, not the shared snake-case one.
public struct AITradesConfirmRequest: Codable, Sendable, Equatable {
    public let portfolioListId: String
    public let trades: [AIReviewedTrade]

    public init(portfolioListId: String, trades: [AIReviewedTrade]) {
        self.portfolioListId = portfolioListId; self.trades = trades
    }
}

/// One entry of a confirm 422's `rowErrors`. `index` is into the submitted trades.
public struct AITradeRowError: Codable, Sendable, Equatable {
    public let index: Int
    public let code: String
    public let message: String

    public init(index: Int, code: String, message: String) {
        self.index = index; self.code = code; self.message = message
    }
}

/// The 422 body of a refused trades confirm: `{reason, rowErrors}`.
public struct AITradesRefusalResponse: Codable, Sendable, Equatable {
    public let reason: String?
    public let rowErrors: [AITradeRowError]

    public init(reason: String?, rowErrors: [AITradeRowError]) {
        self.reason = reason; self.rowErrors = rowErrors
    }

    private enum CodingKeys: String, CodingKey { case reason, rowErrors }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        rowErrors = (try? container.decodeIfPresent([AITradeRowError].self, forKey: .rowErrors)) ?? []
    }
}

// MARK: - Holdings card (`update_holdings`)

/// One row of the stored holdings card. `shares`, `avgPrice` and `buyDate` are
/// null when the file did not say; `needsCost` marks a row with no cost.
public struct AIProposedHolding: Codable, Sendable, Equatable {
    public let symbol: String
    public let shares: Double?
    public let avgPrice: Double?
    public let buyDate: String?
    /// `none`, `manual`, `imported` or `mixed`: what the portfolio holds already.
    public let existing: String
    public let willReplaceImport: Bool
    public let needsCost: Bool

    public init(symbol: String, shares: Double?, avgPrice: Double?, buyDate: String?, existing: String, willReplaceImport: Bool, needsCost: Bool) {
        self.symbol = symbol; self.shares = shares; self.avgPrice = avgPrice; self.buyDate = buyDate
        self.existing = existing; self.willReplaceImport = willReplaceImport; self.needsCost = needsCost
    }

    private enum CodingKeys: String, CodingKey {
        case symbol, shares, avgPrice, buyDate, existing, willReplaceImport, needsCost
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        shares = try container.decodeIfPresent(Double.self, forKey: .shares)
        avgPrice = try container.decodeIfPresent(Double.self, forKey: .avgPrice)
        buyDate = try container.decodeIfPresent(String.self, forKey: .buyDate)
        existing = try container.decodeIfPresent(String.self, forKey: .existing) ?? "none"
        willReplaceImport = try container.decodeIfPresent(Bool.self, forKey: .willReplaceImport) ?? false
        needsCost = try container.decodeIfPresent(Bool.self, forKey: .needsCost) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(shares, forKey: .shares)
        try container.encode(avgPrice, forKey: .avgPrice)
        try container.encode(buyDate, forKey: .buyDate)
        try container.encode(existing, forKey: .existing)
        try container.encode(willReplaceImport, forKey: .willReplaceImport)
        try container.encode(needsCost, forKey: .needsCost)
    }
}

/// The stored `arguments` of an `update_holdings` pending action (the backend's
/// `assistant/holdings.go`). The keys are camel case; read it with
/// `decode(arguments:)`, which uses a plain decoder.
public struct AIProposedHoldings: Codable, Sendable, Equatable {
    public let portfolioListId: String
    public let fromCsv: Bool
    public let rows: [AIProposedHolding]

    public init(portfolioListId: String, fromCsv: Bool, rows: [AIProposedHolding]) {
        self.portfolioListId = portfolioListId; self.fromCsv = fromCsv; self.rows = rows
    }

    /// The card in a pending action's `arguments`, or nil when they cannot be
    /// read or hold no rows; the client then shows its plain card.
    public static func decode(arguments: String) -> AIProposedHoldings? {
        guard let proposal = try? JSONDecoder().decode(AIProposedHoldings.self, from: Data(arguments.utf8)),
              !proposal.rows.isEmpty
        else { return nil }
        return proposal
    }
}

/// One reviewed row of the holdings confirm body. A nil value is left out.
public struct AIReviewedHolding: Codable, Sendable, Equatable {
    public let symbol: String
    public let shares: Double?
    public let avgPrice: Double?
    public let buyDate: String?

    public init(symbol: String, shares: Double?, avgPrice: Double?, buyDate: String?) {
        self.symbol = symbol; self.shares = shares; self.avgPrice = avgPrice; self.buyDate = buyDate
    }
}

/// `POST /v1/ai/assistant/actions/:id/confirm` for `update_holdings`: only the
/// ticked rows, as they stand on the card, and never an empty list. The keys
/// are camel case; encode with a plain encoder, not the shared snake-case one.
public struct AIReviewedHoldings: Codable, Sendable, Equatable {
    public let portfolioListId: String?
    public let replaceExisting: Bool
    public let rows: [AIReviewedHolding]

    public init(portfolioListId: String?, replaceExisting: Bool, rows: [AIReviewedHolding]) {
        self.portfolioListId = portfolioListId; self.replaceExisting = replaceExisting; self.rows = rows
    }
}

/// One entry of a holdings confirm 422's `rows`. `index` is into the rows that
/// were **sent**, not the card's full list.
public struct AIHoldingRowError: Codable, Sendable, Equatable {
    public let index: Int
    public let message: String

    public init(index: Int, message: String) {
        self.index = index; self.message = message
    }
}

/// The 422 body of a refused holdings confirm: `{reason, code?, symbols?, rows?}`.
public struct AIHoldingsRefusalResponse: Codable, Sendable, Equatable {
    public static let collisionCode = "holdings_collision"

    public let reason: String?
    public let code: String?
    public let symbols: [String]
    public let rows: [AIHoldingRowError]

    public init(reason: String?, code: String?, symbols: [String], rows: [AIHoldingRowError]) {
        self.reason = reason; self.code = code; self.symbols = symbols; self.rows = rows
    }

    private enum CodingKeys: String, CodingKey { case reason, code, symbols, rows }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        code = try? container.decodeIfPresent(String.self, forKey: .code)
        symbols = (try? container.decodeIfPresent([String].self, forKey: .symbols)) ?? []
        rows = (try? container.decodeIfPresent([AIHoldingRowError].self, forKey: .rows)) ?? []
    }
}
