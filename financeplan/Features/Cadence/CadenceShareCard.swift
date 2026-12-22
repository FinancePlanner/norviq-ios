import CoreTransferable
import StockPlanShared
import SwiftUI
import UniformTypeIdentifiers

/// What the Cadence share image says, worked out from the server's detail.
/// Pure, so the copy rules are unit-tested. Monthly only: it is the free
/// timeframe, so whoever sees the image can open the same reading.
nonisolated struct CadenceShareCardModel: Equatable, Sendable {
  struct LevelLine: Equatable, Sendable {
    let level: CadenceStockTabModel.Level
    /// "2x below $55.10".
    let text: String
  }

  /// At most this many zone prices on the card; the nearest to the close.
  static let maxLevels = 3

  let symbol: String
  /// "RKLB · Monthly · 18 Dec 2026".
  let title: String
  let kind: CadenceZoneKind
  let isShortHistory: Bool
  let chartPoints: [CadenceStockTabModel.ChartPoint]
  let levels: [LevelLine]
  /// "Last close $70.12".
  let closeLine: String

  static var footer: String {
    String(localized: "Cadence ranks price against the stock's own history. Not financial advice.")
  }

  /// Nil unless the monthly timeframe has a reading with a real zone: an
  /// unranked or unknown zone has nothing to share.
  init?(
    detail: CadenceStockDetailDTO,
    currencyCode: String?,
    locale: Locale = MoneyFormatter.defaultLocale,
    calendar: Calendar = .current
  ) {
    let tab = CadenceStockTabModel(detail: detail, timeframe: "M", locale: locale, calendar: calendar)
    guard tab.state == .ready, let headline = tab.headline,
      let tf = detail.timeframes["M"], let reading = tf.forming ?? tf.confirmed,
      ![.insufficient, .unknown].contains(headline.kind)
    else { return nil }

    symbol = detail.symbol.uppercased()
    kind = headline.kind
    isShortHistory = headline.isShortHistory
    chartPoints = tab.chartPoints

    var parts = [symbol, String(localized: "Monthly")]
    if let asOf = headline.asOf {
      parts.append(Self.dayText(asOf, locale: locale, calendar: calendar))
    }
    title = parts.joined(separator: " · ")

    let price = { (value: Double) in CadenceStockTab.price(value, currencyCode: currencyCode, locale: locale) }
    closeLine = String(localized: "Last close \(price(reading.close))")

    // The tab model picks the lens that leads, as the "Where zones start"
    // card shows it.
    levels = Self.nearest(tab.levels, to: reading.close)
      .map { level in
        let title = CadenceZoneStyle.of(level.kind).title
        let text = level.isUpper
          ? String(localized: "\(title) above \(price(level.price))")
          : String(localized: "\(title) below \(price(level.price))")
        return LevelLine(level: level, text: text)
      }
  }

  /// The `maxLevels` levels nearest the close, highest price first, so the
  /// list reads top to bottom like the chart.
  static func nearest(_ levels: [CadenceStockTabModel.Level], to close: Double) -> [CadenceStockTabModel.Level] {
    levels
      .sorted { abs($0.price - close) < abs($1.price - close) }
      .prefix(maxLevels)
      .sorted { $0.price > $1.price }
  }

  /// "18 Dec 2026" in the reader's language, day first in every locale.
  static func dayText(_ date: Date, locale: Locale, calendar: Calendar) -> String {
    let style = Date.VerbatimFormatStyle(
      format: "\(day: .defaultDigits) \(month: .abbreviated) \(year: .defaultDigits)",
      locale: locale, timeZone: calendar.timeZone, calendar: calendar
    )
    return date.formatted(style)
  }
}

/// The Cadence image shared from the stock page: 360×450 points, rendered at
/// 3x to 1080×1350. Always dark, whatever the phone's setting, so it matches
/// the web Cadence card and both platforms share the same image. Flat fills
/// only: no glow, no candlesticks (only month-end closes are stored), no
/// return figures.
struct CadenceShareCard: View {
  static let size = CGSize(width: 360, height: 450)
  static let scale: CGFloat = 3

  let model: CadenceShareCardModel
  let currencyCode: String?

  /// Fixed, so the image is the same on every phone and on the web.
  static let colorScheme: ColorScheme = .dark

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
      Text(verbatim: model.title)
        .typography(.small, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.foreground)
        .lineLimit(1)
        .minimumScaleFactor(0.8)

      HStack(spacing: AppTheme.Spacing.sm) {
        CadenceZoneBadge(kind: model.kind)
        if model.isShortHistory {
          Text("Short history")
            .typography(.caption, weight: .semibold)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        Spacer(minLength: 0)
      }

      CadenceZoneChart(
        points: model.chartPoints,
        levels: model.levels.map(\.level),
        isGolden: CadenceZoneStyle.of(model.kind).isGolden,
        currencyCode: currencyCode,
        height: 170
      )

      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        ForEach(model.levels, id: \.level.kind) { line in
          HStack(spacing: AppTheme.Spacing.sm) {
            Circle()
              .fill(CadenceZoneStyle.of(line.level.kind).color)
              .frame(width: 6, height: 6)
            Text(verbatim: line.text)
              .typography(.caption)
              .monospacedDigit()
              .foregroundStyle(AppTheme.Colors.foreground)
          }
        }
        Text(verbatim: model.closeLine)
          .typography(.caption, weight: .semibold)
          .monospacedDigit()
          .foregroundStyle(AppTheme.Colors.foreground)
      }

      Spacer(minLength: 0)

      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        Rectangle().fill(AppTheme.Colors.separator).frame(height: 1)
        Text(verbatim: CadenceShareCardModel.footer)
          .typography(.nano)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .center) {
          Image("NorviqFullLogo")
            .resizable()
            .scaledToFit()
            .frame(height: 24)
            .accessibilityLabel("Norviq")
          Spacer()
          Text(verbatim: "norviq.org")
            .typography(.caption, weight: .semibold)
            .foregroundStyle(AppTheme.Colors.tint)
        }
      }
    }
    .padding(AppTheme.Spacing.xl)
    .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    .background(AppTheme.Colors.pageBackground)
    .environment(\.colorScheme, Self.colorScheme)
    // Fixed type: the image is the same whatever text size the phone uses.
    .dynamicTypeSize(.large)
  }

  /// The image to share, 1080×1350.
  @MainActor
  static func render(model: CadenceShareCardModel, currencyCode: String?) -> UIImage? {
    ChartExporter.exportToImage(
      CadenceShareCard(model: model, currencyCode: currencyCode),
      size: size,
      scale: scale
    )
  }
}

/// What the share menu's Cadence item hands to `ShareLink`. The PNG is
/// rendered only when the share sheet asks for it, never when the stock
/// page opens.
nonisolated struct CadenceShareItem: Transferable, Equatable, Sendable {
  enum RenderError: Error {
    case failed
  }

  let model: CadenceShareCardModel
  let currencyCode: String?

  var fileName: String { "norviq-cadence-\(model.symbol).png" }

  /// Renders the card on the main actor, where `ImageRenderer` must run.
  func pngData() async throws -> Data {
    let model = model
    let currencyCode = currencyCode
    let data = await MainActor.run {
      CadenceShareCard.render(model: model, currencyCode: currencyCode)?.pngData()
    }
    guard let data else { throw RenderError.failed }
    return data
  }

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .png) { item in
      try await item.pngData()
    }
    .suggestedFileName { $0.fileName }
  }
}

/// Shares the Cadence card. The stock page's share menu and the Cadence tab
/// use the same link, so both hand over the same image.
struct CadenceShareLink<Content: View>: View {
  let item: CadenceShareItem
  @ViewBuilder let label: () -> Content

  var body: some View {
    ShareLink(
      item: item,
      message: Text(verbatim: "norviq.org"),
      preview: SharePreview(
        Text(verbatim: "\(item.model.symbol) · Cadence"),
        image: Image("NorviqIcon")
      ),
      label: label
    )
  }
}
