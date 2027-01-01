//
//  ManualImportScreen.swift
//  financeplan
//
import StockPlanShared
import SwiftUI

struct ManualImportScreen: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @StateObject private var viewModel = ManualImportViewModel()
  @State private var errorToast: ToastData?
  @State private var entriesVisible = false
  var headerNamespace: Namespace.ID?

  let onBack: () -> Void
  let onDone: ([ImportedPosition]) -> Void

  var body: some View {
    VStack(spacing: 0) {
      // Custom nav bar
      OnboardingNavBar(
        title: "Manual Import",
        icon: "square.and.pencil",
        namespace: headerNamespace,
        onBack: onBack
      )

      ScrollView {
        VStack(spacing: 16) {
          // Instructions
          HStack(spacing: 12) {
            Image(systemName: "info.circle.fill")
              .font(.title3)
              .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))

            Text(
              "Enter each position with its ticker symbol, quantity, and buy price."
            )
            .typography(.small)
            .foregroundStyle(.secondary)
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AppTheme.Colors.tintSoft(for: colorScheme).opacity(0.4), in: .rect(cornerRadius: AppTheme.Radius.card))
          .appCardSurface(cornerRadius: AppTheme.Radius.card)
          .padding(.horizontal, 20)
          .padding(.top, 16)

          // Entry cards
          ForEach($viewModel.entries) { $entry in
            let entryID = entry.id
            let displayNumber = (viewModel.entries.firstIndex { $0.id == entryID } ?? 0) + 1

            ManualEntryCard(entry: $entry, index: displayNumber) {
              guard viewModel.entries.count > 1,
                    let offset = viewModel.entries.firstIndex(where: { $0.id == entryID })
              else { return }

              withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                viewModel.removeRows(at: IndexSet(integer: offset))
              }
            }
            .padding(.horizontal, 20)
            .transition(.asymmetric(
              insertion: .scale(scale: 0.9).combined(with: .opacity).combined(with: .move(edge: .top)),
              removal: .scale(scale: 0.9).combined(with: .opacity)
            ))
          }

          // Add row button
          Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75)) {
              viewModel.addRow()
            }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "plus.circle.fill")
                .font(.title3)
              Text("Add Another Position")
                .typography(.small, weight: .semibold)
            }
            .foregroundStyle(AppTheme.Colors.tint(for: colorScheme))
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                  AppTheme.Colors.tint(for: colorScheme).opacity(0.3),
                  style: StrokeStyle(lineWidth: 1.5, dash: [8, 5])
                )
            )
          }
          .padding(.horizontal, 20)
          .padding(.top, 4)

          Spacer(minLength: 100)
        }
      }
      .scrollDismissesKeyboard(.interactively)

      // Bottom bar
      VStack(spacing: 0) {
        Divider().opacity(0.3)

        bottomBarLayout {
          Text("\(viewModel.buildPositions().count) positions ready")
            .typography(.small)
            .foregroundStyle(.secondary)

          Button {
            submitManualImport()
          } label: {
            HStack(spacing: 6) {
              Text("Continue")
                .font(.headline)
                .fontWeight(.bold)
              Image(systemName: "arrow.right")
                .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(AppTheme.Colors.onTint)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(
              Capsule()
                .fill(AppTheme.Colors.tint(for: colorScheme))
            )
          }
          .disabled(viewModel.entries.allSatisfy { $0.symbol.isEmpty })
          .opacity(viewModel.entries.allSatisfy { $0.symbol.isEmpty } ? 0.5 : 1)
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .appBottomBarGlass()
      }
    }
    .background(MeshGradientBackground().ignoresSafeArea())
    .toastOverlay($errorToast)
  }

  /// At the accessibility sizes the text goes above the button: side by side,
  /// "Continue" broke in the middle of the word.
  private var bottomBarLayout: AnyLayout {
    typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 12))
  }

  private func submitManualImport() {
    errorToast = nil
    Task {
      do {
        onDone(try await viewModel.importEntries())
      } catch {
        errorToast = .error(
          (error as? LocalizedError)?.errorDescription
            ?? "Could not import stocks. Please try again."
        )
      }
    }
  }
}
