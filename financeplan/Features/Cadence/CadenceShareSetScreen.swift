import StockPlanShared
import SwiftUI

/// The stocks to share, in the order picked. Presented as a sheet, so every
/// screen with a Cadence reading can open it whatever its navigation stack.
nonisolated struct CadenceShareRequest: Identifiable, Equatable, Sendable {
  let symbols: [String]
  var id: String { symbols.joined(separator: ",") }

  init(symbols: [String]) {
    self.symbols = symbols
  }

  /// Nil unless the monthly timeframe has a reading with a real zone: an
  /// unranked or unknown zone has nothing to share.
  init?(detail: CadenceStockDetailDTO) {
    let tab = CadenceStockTabModel(detail: detail, timeframe: "M")
    guard tab.state == .ready, let kind = tab.headline?.kind, ![.insufficient, .unknown].contains(kind) else {
      return nil
    }
    self.init(symbols: [detail.symbol.uppercased()])
  }
}

extension View {
  func cadenceShareSheet(_ request: Binding<CadenceShareRequest?>) -> some View {
    modifier(CadenceShareSheet(request: request))
  }
}

private struct CadenceShareSheet: ViewModifier {
  @Binding var request: CadenceShareRequest?
  @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.english.rawValue

  func body(content: Content) -> some View {
    content.sheet(item: $request) { request in
      NavigationStack {
        CadenceShareSetScreen(
          model: CadenceShareSetModel(symbols: request.symbols, language: AppLanguage.from(appLanguage).rawValue)
        )
      }
    }
  }
}

/// One post per stock: an image, an editable text, copy and share.
struct CadenceShareSetScreen: View {
  @State private var model: CadenceShareSetModel
  @State private var sharing: SharedImage?
  @State private var copiedSymbol: String?
  @Environment(\.dismiss) private var dismiss

  private struct SharedImage: Identifiable {
    let id = UUID()
    let name: String
    let picture: CadenceShareSetModel.Picture
    /// Names only: never translated.
    var title: String { "\(name) · Cadence" }
  }

  init(model: CadenceShareSetModel) {
    _model = State(initialValue: model)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
        content
      }
      .padding()
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .scrollDismissesKeyboard(.interactively)
    .vigilScreenBackground()
    .navigationTitle("Share stocks")
    .vigilInlineNavigationBar()
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") { dismiss() }
          .accessibilityIdentifier("cadence.share.done")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("cadence.shareScreen")
    // A swipe must not throw away what was typed; Done still closes.
    .interactiveDismissDisabled(model.hasEdits)
    .task { await model.load() }
    .task(id: model.imageRequest) { await model.loadImages() }
    .sheet(item: $sharing) { shared in
      ShareSheet(items: [
        LPLinkMetadataActivityItemSource(
          title: shared.title, item: shared.picture.file, previewImage: shared.picture.preview
        )
      ])
      .presentationDetents([.medium, .large])
    }
  }

  @ViewBuilder private var content: some View {
    switch model.phase {
    case .loading:
      ProgressView()
        .frame(maxWidth: .infinity, minHeight: 160)
        .accessibilityLabel("Loading Cadence")
    case .off:
      note("Cadence isn't on for your account yet.")
    case let .failed(message):
      GlassCard {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
          Text("Couldn't load Cadence").typography(.small, weight: .semibold)
          secondary(Text(verbatim: message))
          Button("Try again") { Task { await model.load() } }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    case .ready:
      if !model.skipped.isEmpty {
        secondary(Text("Left out, no Cadence reading yet: \(model.skipped.joined(separator: ", "))"))
          .accessibilityIdentifier("cadence.share.skipped")
      }
      if model.items.isEmpty {
        note("Choose stocks that have a Cadence reading.")
      } else {
        options
        if model.isThread, model.showsOverview { overviewCard }
        ForEach(Array(model.items.enumerated()), id: \.element.symbol) { index, item in
          postCard(item, position: index + 1)
        }
      }
    }
  }

  private var options: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        Picker("Image shape", selection: $model.shape) {
          Text("Wide").tag(CadenceShareShape.wide)
          Text("Portrait").tag(CadenceShareShape.portrait)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("cadence.share.shape")
        if model.isThread {
          Toggle("Overview image", isOn: $model.showsOverview)
            .accessibilityIdentifier("cadence.share.overview")
        }
        if !model.offeredKinds.isEmpty {
          Divider()
          VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Add to the text")
              .typography(.small, weight: .semibold)
              .accessibilityAddTraits(.isHeader)
            secondary(Text("Your own figures, for stocks you hold. They are never on an image."))
          }
          ForEach(model.offeredKinds, id: \.self) { kind in
            Toggle(isOn: Binding { model.shownKinds.contains(kind) } set: { model.setShown(kind, $0) }) {
              Text(verbatim: Self.title(kind))
            }
            .accessibilityIdentifier("cadence.share.\(kind.rawValue)")
          }
        }
      }
      .typography(.small)
      .tint(AppTheme.Colors.tint)
    }
  }

  private static func title(_ kind: CadenceSharePrivateKind) -> String {
    switch kind {
    case .amount: String(localized: "Amount invested")
    case .share: String(localized: "Portfolio share")
    case .averagePrice: String(localized: "Average price")
    }
  }

  private var overviewCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        Text("Overview")
          .typography(.small, weight: .semibold)
          .accessibilityAddTraits(.isHeader)
        image(.overview, name: String(localized: "Overview"))
        shareButton(.overview, name: String(localized: "Overview"))
      }
    }
  }

  private func postCard(_ item: CadenceShareItemDTO, position: Int) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
          Text(verbatim: model.isThread ? "\(position). \(item.symbol)" : item.symbol)
            .typography(.small, weight: .semibold)
          if let name = item.name { secondary(Text(verbatim: name)) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        image(.stock(item.symbol), name: item.symbol)
        TextField(
          text: Binding { model.texts[item.symbol] ?? "" } set: {
            model.texts[item.symbol] = $0
            if copiedSymbol == item.symbol { copiedSymbol = nil }
          },
          axis: .vertical
        ) { EmptyView() }
          .typography(.small)
          .lineLimit(3...)
          .padding(AppTheme.Spacing.md)
          .background(AppTheme.Colors.secondaryText.opacity(0.1), in: .rect(cornerRadius: AppTheme.Radius.control))
          .accessibilityLabel(Text("Text of the post: \(item.symbol)"))
          .accessibilityIdentifier("cadence.share.text.\(item.symbol)")
        ViewThatFits(in: .horizontal) {
          HStack(spacing: AppTheme.Spacing.sm) { postButtons(item) }
          VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) { postButtons(item) }
        }
      }
    }
  }

  @ViewBuilder private func postButtons(_ item: CadenceShareItemDTO) -> some View {
    let isCopied = copiedSymbol == item.symbol
    Button {
      UIPasteboard.general.string = model.texts[item.symbol] ?? ""
      copiedSymbol = item.symbol
      AccessibilityNotification.Announcement(String(localized: "Text copied")).post()
    } label: {
      Label(isCopied ? "Text copied" : "Copy text", systemImage: isCopied ? "checkmark" : "doc.on.doc")
    }
    .buttonStyle(.bordered)
    .accessibilityLabel(Text("Copy text: \(item.symbol)"))
    .accessibilityIdentifier("cadence.share.copy.\(item.symbol)")
    shareButton(.stock(item.symbol), name: item.symbol)
  }

  private func shareButton(_ post: CadenceShareSetModel.Post, name: String) -> some View {
    Button {
      if case let .loaded(picture)? = model.image(post) {
        sharing = SharedImage(name: name, picture: picture)
      }
    } label: {
      Label("Share image", systemImage: "square.and.arrow.up")
    }
    .buttonStyle(.bordered)
    .disabled(!isLoaded(post))
    .accessibilityLabel(Text("Share image: \(name)"))
    .accessibilityIdentifier("cadence.share.image.\(identifier(post))")
  }

  private func isLoaded(_ post: CadenceShareSetModel.Post) -> Bool {
    if case .loaded? = model.image(post) { true } else { false }
  }

  private func identifier(_ post: CadenceShareSetModel.Post) -> String {
    if case let .stock(symbol) = post { symbol } else { "overview" }
  }

  @ViewBuilder private func image(_ post: CadenceShareSetModel.Post, name: String) -> some View {
    switch model.image(post) {
    case let .loaded(picture)?:
      Image(uiImage: picture.preview)
        .resizable()
        .aspectRatio(model.shape.aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: AppTheme.Radius.control))
        .accessibilityLabel(Text("Cadence image of \(name)"))
    case .failed?:
      // Not in a fixed shape: the words need room at large text sizes.
      VStack(spacing: AppTheme.Spacing.sm) {
        secondary(Text("Couldn't get the image. Try again in a minute."))
          .multilineTextAlignment(.center)
        Button("Try again") { model.retryImage(post) }
          .buttonStyle(.bordered)
          .accessibilityLabel(Text("Try again: \(name)"))
      }
      .frame(maxWidth: .infinity, minHeight: 160)
    case nil:
      Color.clear
        .aspectRatio(model.shape.aspectRatio, contentMode: .fit)
        .overlay { ProgressView() }
        .background(AppTheme.Colors.secondaryText.opacity(0.1), in: .rect(cornerRadius: AppTheme.Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Drawing the image…"))
    }
  }

  private func secondary(_ text: Text) -> some View {
    text
      .typography(.caption)
      .foregroundStyle(AppTheme.Colors.secondaryText)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func note(_ text: LocalizedStringKey) -> some View {
    GlassCard {
      secondary(Text(text)).frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityIdentifier("cadence.share.note")
  }
}
