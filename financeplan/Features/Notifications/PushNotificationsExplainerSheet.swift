import SwiftUI

struct PushNotificationsExplainerSheet: View {
  let onEnable: () async -> Void
  let onNotNow: () -> Void

  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    NavigationStack {
      ViewThatFits(in: .vertical) {
        VStack(alignment: .leading, spacing: 16) {
          explanation
          Spacer(minLength: 0)
          answers
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)

        // Larger text: the explanation scrolls, both answers stay on the screen.
        ScrollView {
          explanation
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom) {
          answers
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(.bar)
        }
      }
      .navigationTitle("Notifications")
      .navigationBarTitleDisplayMode(.inline)
    }
    // A half sheet is too short for the Portuguese text at the normal size.
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.65)])
    .presentationDragIndicator(.visible)
  }

  private var explanation: some View {
    VStack(alignment: .leading, spacing: 16) {
      Image(systemName: "bell.badge.fill")
        .font(.largeTitle.bold())
        .foregroundStyle(.tint)

      Text("Stay on top of target hits")
        .font(.title2.weight(.semibold))

      Text("Enable notifications to get alerts when your bull/base/bear targets are reached.")
        .foregroundStyle(.secondary)

      VStack(alignment: .leading, spacing: 10) {
        Label("Target price alerts", systemImage: "chart.line.uptrend.xyaxis")
        Label("One tap to manage in Settings", systemImage: "gearshape")
        Label("You can opt out at any time", systemImage: "hand.raised")
      }
      .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var answers: some View {
    VStack(spacing: 16) {
      Button {
        Task {
          await onEnable()
        }
      } label: {
        Text("Enable Notifications")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)

      Button("Not now", role: .cancel, action: onNotNow)
        .frame(maxWidth: .infinity)
    }
  }
}
