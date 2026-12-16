import StockPlanShared
import SwiftUI

/// "Focus this week": the user's own short list, next to "Your focus today",
/// which the app works out. Points are ticked off here and stay for a week.
struct FocusWeekSection: View {
  @Bindable var viewModel: FocusPointsViewModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Focus this week")
        .typography(.headline)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isHeader)

      GlassCard {
        VStack(alignment: .leading, spacing: 4) {
          if viewModel.loadFailed {
            failedRow
          } else if viewModel.hasLoaded {
            draftRow
            if let message = viewModel.errorMessage {
              Text(verbatim: message)
                .typography(.caption)
                .foregroundStyle(AppTheme.Colors.danger)
            }
            points
          } else {
            ProgressView("Loading focus points...")
              .frame(maxWidth: .infinity, minHeight: 44)
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("today.focusWeek")
  }

  private var draftRow: some View {
    HStack(spacing: 8) {
      TextField("Add a focus point", text: $viewModel.draftTitle)
        .typography(.body)
        .textInputAutocapitalization(.sentences)
        .submitLabel(.done)
        .onSubmit(submit)
      Button(action: submit) {
        Group {
          if viewModel.isSubmitting {
            ProgressView()
          } else {
            Image(systemName: "plus.circle.fill")
          }
        }
        .frame(width: 44, height: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .disabled(!viewModel.canSubmit)
      .foregroundStyle(viewModel.canSubmit ? AppTheme.Colors.tint : AppTheme.Colors.tertiaryText)
      .accessibilityLabel(Text("Add Focus Point"))
    }
    .frame(minHeight: 44)
  }

  @ViewBuilder private var points: some View {
    if viewModel.visiblePoints.isEmpty {
      Text("No focus points yet. Add one to start tracking this week.")
        .typography(.small)
        .foregroundStyle(AppTheme.Colors.secondaryText)
    } else {
      ForEach(viewModel.visiblePoints) { point in
        Divider()
        row(point)
      }
    }
  }

  private func row(_ point: GoalResponse) -> some View {
    let done = point.status == .completed
    return Button {
      Task { await viewModel.toggleStatus(for: point) }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(done ? AppTheme.Colors.success : AppTheme.Colors.secondaryText)
          .accessibilityHidden(true)
        Text(verbatim: point.title)
          .typography(.body)
          .strikethrough(done)
          .foregroundStyle(done ? AppTheme.Colors.secondaryText : AppTheme.Colors.foreground)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
        if viewModel.pendingStatusUpdates.contains(point.id) {
          ProgressView().controlSize(.small)
        } else if point.statusUpdatedBy == .system {
          // Ticked off by the app, so not the user's to change.
          Image(systemName: "checkmark.seal")
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .accessibilityLabel(Text("Updated automatically"))
        }
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(!viewModel.canToggle(point))
    .accessibilityAddTraits(done ? .isSelected : [])
  }

  private var failedRow: some View {
    HStack(spacing: 8) {
      Text("Focus points could not be loaded.")
        .typography(.body)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Spacer(minLength: 8)
      Button {
        Task { await viewModel.load() }
      } label: {
        Text("Try Again")
          .typography(.small, weight: .semibold)
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .foregroundStyle(AppTheme.Colors.tint)
    }
  }

  private func submit() {
    Task { await viewModel.createFromDraft() }
  }
}
