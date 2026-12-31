import SwiftUI

/// Pick two or three companies, see them side by side as an image, share it.
struct CompareCompaniesScreen: View {
  @State private var model: CompareCompaniesModel
  @State private var search = AssetSearchViewModel(includeReturns: false)
  /// Moves on to ask for the same image again after a failure.
  @State private var attempt = 0
  @State private var isSharing = false
  @FocusState private var isSearching: Bool
  @AccessibilityFocusState private var spoken: Spoken?
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.english.rawValue

  init(symbols: [String] = []) {
    _model = State(initialValue: CompareCompaniesModel(symbols: symbols))
  }

  /// Where VoiceOver goes when the button that was pressed goes away.
  private enum Spoken: Hashable {
    case company(String), search, progress
  }

  private struct Wanted: Equatable {
    let symbols: [String]
    let language: String
    let attempt: Int
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        VigilPageHeader(watch: .wealth, title: "Compare companies")
        picker
        image
      }
      .padding()
      .maxContentWidth(regularSizeClass: ContentWidth.form)
    }
    .scrollDismissesKeyboard(.interactively)
    .vigilScreenBackground()
    .vigilNavigationTitle("Compare companies")
    .vigilInlineNavigationBar()
    .task(id: Wanted(symbols: model.symbols, language: language, attempt: attempt)) {
      // The picture arrives seconds later, away from where VoiceOver is.
      if await model.load(language: language), let outcome {
        AccessibilityNotification.Announcement(outcome).post()
      }
    }
    .onChange(of: search.query) { search.queryChanged() }
    // Back in the app the next day: the picture may be yesterday's.
    .onChange(of: scenePhase) {
      if scenePhase == .active, !isSharing, case .ready = model.state { attempt += 1 }
    }
    .sheet(isPresented: $isSharing) {
      if case let .ready(ready) = model.state {
        ShareSheet(items: [
          LPLinkMetadataActivityItemSource(
            title: "\(model.title) · Norviq", item: ready.file, previewImage: ready.preview
          ),
          ready.message
        ])
        .presentationDetents([.medium, .large])
      }
    }
  }

  private var language: String { AppLanguage.from(appLanguage).rawValue }

  // MARK: - Companies

  private var picker: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 14) {
        if !model.symbols.isEmpty { chips }
        if !model.isFull {
          searchField
          results
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(hint)
          Text("Only US-listed companies that report in dollars are covered.")
        }
        .font(.footnote)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var hint: LocalizedStringKey {
    if model.symbols.count < CompareCompaniesModel.minimum { return "Choose two or three companies." }
    return model.isFull ? "Remove a company to add another one." : "You can add one more."
  }

  private var chips: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { chipButtons }
      VStack(alignment: .leading, spacing: 8) { chipButtons }
    }
  }

  private var chipButtons: some View {
    ForEach(model.symbols, id: \.self) { symbol in
      Button {
        remove(symbol)
      } label: {
        HStack(spacing: 6) {
          Text(verbatim: symbol)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
          Image(systemName: "xmark").font(.caption2.weight(.bold))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(.quaternary, in: .capsule)
        .contentShape(.capsule)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Remove \(symbol)"))
      .accessibilityFocused($spoken, equals: .company(symbol))
      .accessibilityIdentifier("compareCompanies.chip.\(symbol)")
    }
  }

  private func remove(_ symbol: String) {
    let index = model.symbols.firstIndex(of: symbol) ?? 0
    model.remove(symbol)
    let next = model.symbols.indices.contains(index) ? model.symbols[index] : model.symbols.last
    speak(next.map(Spoken.company) ?? .search)
  }

  private func speak(_ target: Spoken) {
    Task {
      // The view it goes to may only just be there.
      await Task.yield()
      spoken = target
    }
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .accessibilityHidden(true)
      TextField("Search by symbol or name", text: $search.query)
        .focused($isSearching)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .submitLabel(.search)
        .onSubmit { search.queryChanged() }
        .accessibilityFocused($spoken, equals: .search)
        .accessibilityIdentifier("compareCompanies.search")
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 44)
    .background(.quaternary, in: .rect(cornerRadius: AppTheme.Radius.control))
  }

  @ViewBuilder private var results: some View {
    let query = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
    if query.count >= 2 {
      let offered = model.offered(search.results)
      if search.errorMessage != nil {
        VStack(alignment: .leading, spacing: 8) {
          Text("Search is unavailable. Try again in a minute.").font(.subheadline)
          Button("Try again") { search.queryChanged() }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
      } else if !offered.isEmpty {
        VStack(spacing: 0) {
          ForEach(offered.prefix(6)) { result in
            row(result)
          }
        }
      } else if search.isLoading {
        ProgressView("Searching...").font(.subheadline)
      } else if search.answered == query {
        Text("No matches for “\(query)”").font(.subheadline)
      }
    }
  }

  private func row(_ result: AssetSearchResult) -> some View {
    Button {
      model.add(result.symbol)
      search.query = ""
      isSearching = false
      speak(.company(result.symbol))
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: result.symbol).font(.subheadline.weight(.semibold))
          Text(verbatim: result.name)
            .font(.footnote)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        Spacer(minLength: 0)
        Image(systemName: "plus.circle").accessibilityHidden(true)
      }
      .padding(.vertical, 6)
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Add \(result.symbol), \(result.name)"))
    .accessibilityIdentifier("compareCompanies.add.\(result.symbol)")
  }

  // MARK: - Image

  @ViewBuilder private var image: some View {
    switch model.state {
    case .choosing:
      EmptyView()
    case .loading:
      ProgressView("Collecting the figures…")
        .accessibilityFocused($spoken, equals: .progress)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    case let .ready(ready):
      VStack(spacing: 16) {
        Image(uiImage: ready.preview)
          .resizable()
          .scaledToFit()
          .clipShape(.rect(cornerRadius: AppTheme.Radius.control))
          .accessibilityLabel(Text(verbatim: outcome ?? ""))
        Button {
          isSharing = true
        } label: {
          Label("Share image", systemImage: "square.and.arrow.up").font(.headline)
        }
        .buttonStyle(GlowingButtonStyle())
        .accessibilityIdentifier("compareCompanies.share")
      }
    case .refused:
      notice
    case .failed:
      VStack(alignment: .leading, spacing: 12) {
        notice
        Button("Try again") {
          attempt += 1
          speak(.progress)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
      }
    }
  }

  /// What became of the image, on the screen and for VoiceOver.
  private var outcome: String? {
    switch model.state {
    case .choosing, .loading:
      nil
    case .ready:
      localized("Comparison of \(model.symbols.joined(separator: ", "))")
    case let .refused(symbol?):
      localized("We don’t have complete figures for \(symbol). Remove it and choose another company.")
    case .refused:
      localized("We don’t have complete figures for these companies.")
    case .failed(.session):
      localized("Your session expired.")
    case .failed:
      localized("Couldn't get the image. Try again in a minute.")
    }
  }

  /// In the language chosen in the app, which can differ from the bundle's
  /// until the next launch.
  private func localized(_ text: LocalizedStringResource) -> String {
    var text = text
    text.locale = Locale(identifier: AppLanguage.from(appLanguage).localeIdentifier)
    return String(localized: text)
  }

  private var notice: some View {
    GlassCard {
      Text(verbatim: outcome ?? "")
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
