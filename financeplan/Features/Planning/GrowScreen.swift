import Charts
import Factory
import StockPlanShared
import SwiftUI

/// Grow: what this money becomes. A big number, a chart, and the assumptions in plain sight.
struct GrowScreen: View {
  @State private var model: GrowViewModel

  init(model: GrowViewModel = GrowViewModel(service: Container.shared.planningService())) {
    _model = State(initialValue: model)
  }

  var body: some View {
    @Bindable var model = model

    ScrollView {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
        VigilPageHeader(
          watch: .plan,
          title: "Grow",
          subtitle: "What a plan becomes, under assumptions you can change."
        )

        headline
        chart
        inputs(model: $model)
        sensitivity
        assumptions
      }
      .padding(.horizontal, AppTheme.Spacing.md)
      .padding(.bottom, AppTheme.Spacing.xxl)
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .vigilScreenBackground()
    .vigilNavigationTitle("Grow")
    .vigilInlineNavigationBar()
    .hideKeyboardButton()
    .task { await model.loadPrefill() }
  }

  private var headline: some View {
    GlassCard(cornerRadius: AppTheme.Radius.hero) {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        Text(model.showInTodaysMoney ? "In today's money" : "Projected value")
          .typography(.overline)
          .foregroundStyle(.secondary)

        Text(verbatim: MoneyFormatter.whole(model.headlineValue, currencyCode: model.currency))
          .typography(.displayNumber)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .contentTransition(.numericText())

        Text(secondaryLabel)
          .typography(.footnote)
          .foregroundStyle(.secondary)

        if let result = model.result {
          // Smaller before stacked, and never a figure broken over two lines.
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: AppTheme.Spacing.lg) { metrics(result) }
            HStack(alignment: .top, spacing: AppTheme.Spacing.md) { metrics(result, style: .headline) }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) { metrics(result) }
          }
          .padding(.top, AppTheme.Spacing.xs)
        }

        if model.prefilledFromPortfolio {
          Text("Starting amount taken from your portfolio.")
            .typography(.nano)
            .foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var secondaryLabel: String {
    let other = MoneyFormatter.whole(model.secondaryValue, currencyCode: model.currency)
    return model.showInTodaysMoney
      ? String(localized: "Before inflation: \(other)")
      : String(localized: "In today's money: \(other)")
  }

  @ViewBuilder
  private func metrics(_ result: ProjectionResult, style: Typography = .metricNumber) -> some View {
    metric(
      "You put in", value: MoneyFormatter.whole(result.totalContributed, currencyCode: model.currency), style: style)
    metric("Growth", value: MoneyFormatter.whole(result.totalGrowth, currencyCode: model.currency), style: style)
    metric("Growth share", value: percent(model.growthShare, fractionDigits: 0), style: style)
  }

  private func metric(_ label: LocalizedStringKey, value: String, style: Typography) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).typography(.overline).foregroundStyle(.secondary)
      Text(verbatim: value).typography(style).monospacedDigit()
    }
    .lineLimit(1)
    .minimumScaleFactor(0.75)
    .accessibilityElement(children: .combine)
  }

  private func percent(_ fraction: Double, fractionDigits: Int = 1) -> String {
    fraction.formatted(.percent.precision(.fractionLength(fractionDigits)).locale(MoneyFormatter.defaultLocale))
  }

  /// Three lines rather than one. The distance between the projected value and today's money
  /// is the part people underestimate, and it only reads if both are drawn.
  @ViewBuilder private var chart: some View {
    if let result = model.result, result.years.count > 1 {
      ChartCard(title: String(localized: "Over \(model.years) years")) {
        Chart {
          ForEach(result.years) { year in
            LineMark(
              x: .value("Year", year.yearIndex),
              y: .value("Value", year.endingBalanceNominal),
              series: .value("Series", "Projected")
            )
            .foregroundStyle(AppTheme.Colors.tint)

            LineMark(
              x: .value("Year", year.yearIndex),
              y: .value("Value", year.endingBalanceReal),
              series: .value("Series", "In today's money")
            )
            .foregroundStyle(AppTheme.Colors.secondaryTint)
            .lineStyle(Self.todaysMoneyLine)

            AreaMark(
              x: .value("Year", year.yearIndex),
              y: .value("Value", year.cumulativeContributions)
            )
            .foregroundStyle(Self.contributionsFill)
          }
        }
        // The marks have fixed colors, which the built-in legend cannot read.
        .chartLegend(.hidden)
        .frame(height: 220)
        .accessibilityLabel("Projected value against today's money and what you contributed")

        legend
      }
    }
  }

  private static let todaysMoneyLine = StrokeStyle(lineWidth: 2, dash: [5, 4])
  private static let contributionsFill = AppTheme.Colors.tint.opacity(0.18)

  /// In a row where the three names fit, else one below the other.
  private var legend: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppTheme.Spacing.sm) { legendItems.fixedSize() }
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) { legendItems }
    }
    .typography(.caption)
    .foregroundStyle(.secondary)
    .accessibilityIdentifier("grow.chartLegend")
  }

  @ViewBuilder private var legendItems: some View {
    legendItem("Projected value") {
      LegendLine().stroke(AppTheme.Colors.tint, lineWidth: 2)
    }
    legendItem("In today's money") {
      LegendLine().stroke(AppTheme.Colors.secondaryTint, style: Self.todaysMoneyLine)
    }
    legendItem("You put in") {
      Self.contributionsFill
    }
  }

  private func legendItem<Swatch: View>(_ name: LocalizedStringKey, @ViewBuilder swatch: () -> Swatch) -> some View {
    HStack(spacing: AppTheme.Spacing.xs) {
      swatch()
        .frame(width: 14, height: 10)
        .accessibilityHidden(true)
      Text(name)
    }
  }

  private func inputs(model: Bindable<GrowViewModel>) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        currencyField("Starting amount", value: model.initialAmount)
        currencyField("Monthly contribution", value: model.monthlyContribution)

        Stepper(value: model.years, in: 1 ... 60) {
          LabeledContent("Years") { Text("\(self.model.years)").typography(.numeric) }
        }
        .onChange(of: self.model.years) { _, _ in self.model.recompute() }

        slider("Expected return", value: model.annualReturnRate, range: 0 ... 0.15, step: 0.005)
        slider("Inflation", value: model.annualInflationRate, range: 0 ... 0.10, step: 0.001)
        slider("Contribution rises yearly", value: model.annualContributionGrowthRate, range: 0 ... 0.10, step: 0.005)

        Toggle("Show in today's money", isOn: model.showInTodaysMoney)
      }
    }
  }

  private func currencyField(_ label: LocalizedStringKey, value: Binding<Double>) -> some View {
    LabeledContent(label) {
      WholeMoneyField(label: label, value: value, currencyCode: model.currency)
        .onChange(of: value.wrappedValue) { _, _ in model.recompute() }
    }
  }

  private func slider(
    _ label: LocalizedStringKey,
    value: Binding<Double>,
    range: ClosedRange<Double>,
    step: Double
  ) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      LabeledContent(label) {
        Text(verbatim: percent(value.wrappedValue))
          .typography(.numeric)
      }
      // Recomputing on every tick is fine: the projection is at most 1200 iterations of
      // arithmetic on device, so there is no round trip and no debounce to get wrong.
      Slider(value: value, in: range, step: step)
        .onChange(of: value.wrappedValue) { _, _ in model.recompute() }
    }
  }

  @ViewBuilder private var sensitivity: some View {
    if model.sensitivity.isEmpty == false {
      GlassCard {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
          Text("If the return is different")
            .typography(.small, weight: .semibold)

          ForEach(model.sensitivity) { point in
            HStack {
              Text(verbatim: percent(point.annualReturnRate))
                .typography(.numeric)
              if abs(point.annualReturnRate - model.annualReturnRate) < 0.0001 {
                Text("your assumption")
                  .typography(.nano)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Text(verbatim: MoneyFormatter.whole(point.endingValueNominal, currencyCode: model.currency))
                .typography(.numeric)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// Not decoration. A projection that hides its rate is a number generator.
  private var assumptions: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
        Text("What this assumes")
          .typography(.small, weight: .semibold)
        Text("Returns are steady at \(percent(model.annualReturnRate)) a year, compounded monthly. Real markets are not steady.")
          .typography(.nano)
          .foregroundStyle(.secondary)
        Text("Contributions are made at the end of each month.")
          .typography(.nano)
          .foregroundStyle(.secondary)
        Text("Projections, not advice.")
          .typography(.nano)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// A line across the middle of a legend's swatch.
private nonisolated struct LegendLine: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    }
  }
}
