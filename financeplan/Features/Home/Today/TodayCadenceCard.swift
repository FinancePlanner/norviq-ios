import Factory
import Observation
import StockPlanShared
import SwiftUI

/// Holds Today's Cadence signal. The zones come from the shared
/// `CadenceStore`, which keeps them for an hour, so coming back to Today
/// does not ask the server again.
@MainActor
@Observable
final class TodayCadenceModel {
  nonisolated deinit {}

  /// Nil while loading the first time, on an error, with Cadence off, and
  /// with no holding in a low zone: then Today has no Cadence card.
  private(set) var signal: TodayCadenceSignal?

  func load(from store: CadenceStore) async {
    if store.needsProbe { await store.load() }
    guard !Task.isCancelled else { return }
    guard store.isAvailable else {
      signal = nil
      return
    }
    do {
      let items = try await store.zones(scope: .holdings)
      guard !Task.isCancelled else { return }
      signal = TodayCadenceSignal(items: items)
    } catch {
      // Left Today mid-request: what was there stands.
      if Task.isCancelled || CadenceStore.isCancellation(error) { return }
      signal = nil
    }
  }
}

/// The holdings in a low Cadence zone, opening Wealth › Cadence. No gold:
/// that belongs to Cadence's own screens.
struct TodayCadenceCard: View {
  let signal: TodayCadenceSignal
  let onOpen: () -> Void

  var body: some View {
    Button(action: onOpen) {
      GlassCard {
        HStack(spacing: AppTheme.Spacing.sm) {
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            // The product name; the catalog's "Cadence" means frequency.
            Text(verbatim: CadenceZonesScreen.name)
              .typography(.caption, weight: .semibold)
              .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(verbatim: signal.headline)
              .typography(.label, weight: .semibold)
              .foregroundStyle(AppTheme.Colors.foreground)
            if let explanation = signal.explanation {
              Text(verbatim: explanation)
                .typography(.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            if let others = signal.othersLine {
              Text(verbatim: others)
                .typography(.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            }
          }
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tertiaryText)
            .accessibilityHidden(true)
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("today.cadence")
  }
}

/// Loads the signal while Today is on screen. On the page rather than the
/// card: the card draws nothing until there is a signal, and a task on
/// nothing never runs.
private struct TodayCadenceLifecycle: ViewModifier {
  let model: TodayCadenceModel
  let isTodaySelected: Bool
  @InjectedObservable(\Container.cadenceStore) private var store
  @Environment(\.scenePhase) private var scenePhase

  private struct Trigger: Equatable {
    let isVisible: Bool
    let generation: Int
    let isOff: Bool
  }

  private var trigger: Trigger {
    Trigger(
      isVisible: isTodaySelected && scenePhase == .active, generation: store.generation,
      isOff: store.availability == .unavailable)
  }

  func body(content: Content) -> some View {
    content
      .task(id: trigger) {
        guard trigger.isVisible else { return }
        await model.load(from: store)
      }
      // A sold or added holding: the zones kept for the hour are out of date.
      .onReceive(NotificationCenter.default.publisher(for: .portfolioDataDidChange)) { _ in
        store.invalidate()
      }
  }
}

extension View {
  func todayCadenceLifecycle(_ model: TodayCadenceModel, isTodaySelected: Bool) -> some View {
    modifier(TodayCadenceLifecycle(model: model, isTodaySelected: isTodaySelected))
  }
}

// The sample data exists in Debug builds only.
#if DEBUG
#Preview("Cadence on Today") {
  let signal = TodayCadenceSignal(items: CadenceStockPreviewData.list)
  VStack {
    if let signal { TodayCadenceCard(signal: signal) {} }
  }
  .padding()
  .background(AppTheme.Colors.pageBackground)
}
#endif
