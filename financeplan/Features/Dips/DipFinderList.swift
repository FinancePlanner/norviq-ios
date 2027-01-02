import StockPlanShared
import SwiftUI

/// The summary, the two ranked groups and the stocks listed apart.
struct DipFinderList: View {
  let model: DipListModel

  var body: some View {
    if !model.summary.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        Text(verbatim: model.summary)
          .font(.headline)
          .foregroundStyle(AppTheme.Colors.foreground)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("dips.summary")
        if let day = model.asOf {
          Text("Close of \(day)")
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
      }
    }
    ranked(model.belowTitle, model.below)
    ranked(model.aboveTitle, model.above)
    apart(
      "Not enough prices for this comparison",
      "This comparison needs more daily prices than we have. Another one can still work.",
      model.tooFew
    )
    apart(
      "Old price",
      "A stock without a recent close stays out of the ranking and shows its own date.",
      model.old.map { stock in
        .init(
          symbol: stock.symbol, stockID: stock.stockID, price: stock.price,
          note: String(localized: "Close of \(stock.note)")
        )
      }
    )
    if !model.waiting.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        heading("Waiting for prices", "We don't have checked prices for these yet. Prices update once a day.")
        Text(verbatim: model.waiting.joined(separator: ", "))
          .typography(.small, weight: .semibold)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("dips.waiting")
      }
    }
  }

  @ViewBuilder private func ranked(_ title: String, _ rows: [DipListModel.Row]) -> some View {
    if !rows.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        HStack {
          Text(verbatim: title)
            .font(.headline)
            .foregroundStyle(AppTheme.Colors.foreground)
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Text(verbatim: "\(rows.count)")
            .typography(.caption, weight: .semibold)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .accessibilityHidden(true)
        }
        divided(rows) { row in
          DipStockLink(symbol: row.symbol, stockID: row.stockID) { DipRow(row: row) }
        }
      }
    }
  }

  @ViewBuilder private func apart(
    _ title: LocalizedStringKey, _ text: LocalizedStringKey, _ stocks: [DipListModel.Aside]
  ) -> some View {
    if !stocks.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        heading(title, text)
        divided(stocks) { stock in
          DipStockLink(symbol: stock.symbol, stockID: stock.stockID) { DipAsideRow(stock: stock) }
        }
      }
    }
  }

  private func heading(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(title)
        .font(.headline)
        .foregroundStyle(AppTheme.Colors.foreground)
        .accessibilityAddTraits(.isHeader)
      Text(text)
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func divided<Item: Identifiable>(
    _ items: [Item], @ViewBuilder row: @escaping (Item) -> some View
  ) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
        if index > 0 { Divider() }
        row(item)
      }
    }
  }
}

/// A row that opens the stock's page, when there is one.
private struct DipStockLink<Content: View>: View {
  let symbol: String
  let stockID: String?
  @ViewBuilder let content: Content

  var body: some View {
    Group {
      if let stockID {
        NavigationLink(value: PortfolioStockRoute(stockID: stockID, symbol: symbol)) {
          HStack(spacing: AppTheme.Spacing.md) {
            content
            RowChevron()
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        content
      }
    }
    .accessibilityIdentifier("dips.row.\(symbol)")
  }
}

/// Symbol and zone, six months of closes, then the distance over the price.
/// Without the line, and then stacked, where the text leaves no room.
private struct DipRow: View {
  let row: DipListModel.Row
  @Environment(\.dynamicTypeSize) private var typeSize
  /// Lines up the drawn lines: figures differ in width.
  @ScaledMetric(relativeTo: .body) private var figuresWidth: CGFloat = 76

  var body: some View {
    Group {
      if typeSize >= .xxLarge {
        stacked
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: AppTheme.Spacing.md) {
            stock
            Spacer(minLength: 0)
            DipTrendLine(values: row.trend, share: row.trendShare, color: directionColor)
            figures(.trailing).frame(minWidth: figuresWidth, alignment: .trailing)
          }
          stacked
        }
      }
    }
    .padding(.vertical, AppTheme.Spacing.md)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private var stacked: some View {
    HStack(spacing: AppTheme.Spacing.md) {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
        stock
        figures(.leading)
      }
      Spacer(minLength: 0)
    }
  }

  private var stock: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(verbatim: row.symbol)
        .typography(.small, weight: .semibold)
        .lineLimit(1)
        .fixedSize()
      if let zone = row.zone {
        CadenceZoneBadge(kind: zone, size: .small)
      }
    }
  }

  private func figures(_ alignment: HorizontalAlignment) -> some View {
    VStack(alignment: alignment, spacing: 2) {
      Text(verbatim: row.distance)
        .font(.headline)
        .foregroundStyle(directionColor)
      Group {
        Text(verbatim: row.price)
        if let day = row.ownDate { Text(verbatim: day) }
      }
      .typography(.caption)
      .foregroundStyle(AppTheme.Colors.secondaryText)
    }
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
  }

  private var directionColor: Color {
    row.isBelow ? AppTheme.Colors.loss : AppTheme.Colors.gain
  }

  private var spoken: String {
    [
      row.symbol, row.name, row.spoken, row.price, row.ownDate,
      row.zone.map { CadenceZoneStyle.of($0).accessibilityLabel }
    ]
    .compactMap(\.self)
    .joined(separator: ", ")
  }
}

/// Six months of closes with a dot on the newest. A shorter history draws a
/// shorter line, at the right.
private struct DipTrendLine: View {
  let values: [CGFloat]
  let share: CGFloat
  let color: Color

  private static let width: CGFloat = 72
  private static let height: CGFloat = 28
  private static let dot: CGFloat = 5

  var body: some View {
    SparklineShape(values: values)
      .stroke(AppTheme.Colors.foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
      .frame(width: Self.width * share, height: Self.height)
      .overlay(alignment: .topTrailing) {
        if let last = values.last {
          Circle()
            .fill(color)
            .frame(width: Self.dot, height: Self.dot)
            .offset(x: Self.dot / 2, y: Self.height * (1 - last) - Self.dot / 2)
        }
      }
      .frame(width: Self.width, alignment: .trailing)
      .padding(Self.dot / 2)
      .accessibilityHidden(true)
  }
}

private struct DipAsideRow: View {
  let stock: DipListModel.Aside

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.md) {
        name
        Spacer(minLength: 0)
        price(.trailing)
      }
      HStack {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
          name
          price(.leading)
        }
        Spacer(minLength: 0)
      }
    }
    .padding(.vertical, AppTheme.Spacing.md)
    .accessibilityElement(children: .combine)
  }

  private var name: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: stock.symbol).typography(.small, weight: .semibold)
      Text(verbatim: stock.note)
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.warning)
    }
    .fixedSize()
  }

  private func price(_ alignment: HorizontalAlignment) -> some View {
    VStack(alignment: alignment, spacing: 2) {
      Text(verbatim: stock.price).typography(.small).monospacedDigit()
      Text("Not ranked")
        .typography(.caption)
        .foregroundStyle(AppTheme.Colors.secondaryText)
    }
    .fixedSize()
  }
}

/// The way in, above Cadence's zones.
struct DipFinderEntryRow: View {
  @ScaledMetric(relativeTo: .body) private var iconWidth = HubRowButton.iconWidth

  var body: some View {
    NavigationLink(value: WealthRoute.dipFinder) {
      HStack(spacing: AppTheme.Spacing.md) {
        Image(systemName: "chart.line.downtrend.xyaxis")
          .symbolRenderingMode(.monochrome)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .frame(width: iconWidth)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: DipFinderScreen.name)
            .foregroundStyle(AppTheme.Colors.foreground)
          Text("Which of my stocks have fallen, and how far?")
            .typography(.caption)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: AppTheme.Spacing.sm)
        RowChevron()
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("cadence.dipFinder")
  }
}
