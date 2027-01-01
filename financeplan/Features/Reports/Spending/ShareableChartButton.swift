import SwiftUI

private struct IdentifiedImage: Identifiable {
  let id = UUID()
  let uiImage: UIImage
}

/// Shares what it shows as an image.
struct ShareableChartButton<Content: View>: View {
  @Environment(\.displayScale) private var displayScale
  let title: String
  /// Of the image; what does not fit is cut off.
  var height: CGFloat = 600
  @ViewBuilder let content: Content
  @State private var exportedImage: IdentifiedImage?

  var body: some View {
    Button {
      exportChart()
    } label: {
      Label("Share chart", systemImage: "square.and.arrow.up")
        .labelStyle(.iconOnly)
        .budgetLinkArea()
    }
    .sheet(item: $exportedImage) { identified in
      ShareSheet(items: [identified.uiImage])
    }
  }

  @MainActor
  private func exportChart() {
    let exportView = VStack(spacing: 16) {
      Text(title)
        .font(.title2.bold())
        .frame(maxWidth: .infinity, alignment: .leading)
      content
    }
    .padding(24)
    .background(Color(uiColor: .systemBackground))

    if let image = ChartExporter.exportToImage(exportView, size: CGSize(width: 800, height: max(height, 600)), scale: displayScale) {
      exportedImage = IdentifiedImage(uiImage: image)
    }
  }
}
