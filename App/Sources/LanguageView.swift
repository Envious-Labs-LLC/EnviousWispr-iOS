import EnviousWisprDictation
import SwiftUI

extension LanguageList {
  /// One for the app, so a download goes on and keeps its state when its page is left.
  static let app: LanguageList = {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.bool(forKey: "simulatorResetDownloadedLanguages"),
        let defaults = UserDefaults(suiteName: appGroup)
      {
        defaults.removeObject(forKey: "simulator.downloaded")
      }
    #endif
    return LanguageList(choice: DictationSetup.choice, source: DictationSetup.languages)
  }()
}

/// The languages the person speaks, in the three places there are for them.
struct LanguageView: View {
  private let languages = LanguageList.app
  @State private var isAdding = false
  @State private var isEditing = false
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        // Side by side, the largest text has no room for a name.
        let row =
          textSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        row {
          ForEach(languages.yours, id: \.bcp47) { tile($0) }
          ForEach(languages.yours.count..<max(SpeechChoice.most, languages.yours.count), id: \.self)
          {
            place($0)
          }
        }
        if !languages.failedLanguages.isEmpty || languages.isRetryingFailed {
          Card(spacing: 12) {
            ForEach(troubles, id: \.self) { trouble in
              Text(trouble)
                .foregroundStyle(Color(Palette.problem))
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button {
              Task { await languages.retryFailed() }
            } label: {
              HStack(spacing: 8) {
                if languages.isRetryingFailed {
                  ProgressView()
                    .controlSize(.small)
                    .tint(Color(Palette.onButton))
                }
                Text(languages.isRetryingFailed ? "Retrying..." : "Retry failed downloads")
              }
            }
            .buttonStyle(.main)
            .disabled(languages.isRetryingFailed)
            .contentShape(.capsule)
            .accessibilityIdentifier("retry failed downloads")
          }
        }
        if !languages.hasRoom, !isEditing {
          Button("Replace a language") { isAdding = true }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.accent))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        if languages.current.language.languageCode != .english {
          Text("Typing and autocorrect stay in English.")
            .foregroundStyle(Color(Palette.secondaryText))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .font(.subheadline)
      .multilineTextAlignment(.center)
      .screenScrollPadding()
    }
    .background(Wall())
    .navigationTitle("Languages")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if languages.canRemove {
        ToolbarItem(placement: .topBarTrailing) {
          Button(isEditing ? "Done" : "Edit") { withAnimation(.snappy) { isEditing.toggle() } }
        }
      }
    }
    .navigationDestination(isPresented: $isAdding) { AddLanguageView() }
    .task { await languages.refresh() }
  }

  /// One of the person's languages. A tap dictates in it.
  private func tile(_ locale: Locale) -> some View {
    let isCurrent = locale.bcp47 == languages.current.bcp47
    let need = languages.need(of: locale)
    let name = Text(verbatim: locale.ownShortName)
    let region = Text(verbatim: locale.ownRegion ?? " ")
    let readiness = languages.hasRead ? readinessLabel(for: need) : nil
    return Button {
      if isEditing { remove(locale) } else { Task { await languages.use(locale) } }
    } label: {
      VStack(spacing: 8) {
        mark(need, isCurrent: isCurrent).frame(minHeight: 30)
        name.font(.headline).lineLimit(1).minimumScaleFactor(0.6)
        region.font(.footnote).lineLimit(1).minimumScaleFactor(0.7)
          .foregroundStyle(Color(isCurrent ? Palette.onButton : Palette.secondaryText))
        if let readiness {
          statusPill(readiness, for: need, isCurrent: isCurrent)
        }
      }
      .foregroundStyle(Color(isCurrent ? Palette.onButton : Palette.text))
      .padding(.horizontal, 8)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 132)
      .background(Color(isCurrent ? Palette.button : Palette.surface), in: RoundedRectangle.card)
      .overlay {
        if !isCurrent, contrast == .increased {
          RoundedRectangle.card.strokeBorder(Color(Palette.secondaryText))
        }
      }
      .overlay(alignment: .topTrailing) {
        if isEditing {
          Image(systemName: "minus.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color(Palette.problem))
            .font(.title2)
            .offset(x: 6, y: -6)
        }
      }
      .contentShape(RoundedRectangle.card)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isEditing ? "Remove \(locale.nameInApp)" : "\(locale.nameInApp)")
    .readinessAccessibilityValue(readiness)
    .accessibilityAddTraits(isCurrent && !isEditing ? .isSelected : [])
  }

  @ViewBuilder private func mark(_ need: LanguageList.Need, isCurrent: Bool) -> some View {
    switch need {
    case .nothing, .unsupported:
      Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle").font(.title2)
        .opacity(isCurrent ? 1 : 0.45)
    case .download:
      Image(systemName: "arrow.down.circle").font(.title2)
    case .downloading(let progress):
      DownloadRing(progress: progress)
    case .failed:
      Image(systemName: "arrow.clockwise.circle")
        .font(.title2)
        .foregroundStyle(Color(isCurrent ? Palette.onButton : Palette.problem))
    }
  }

  private func statusPill(
    _ label: String,
    for need: LanguageList.Need,
    isCurrent: Bool
  ) -> some View {
    let textColor: Color
    let fillColor: Color
    if isCurrent {
      textColor = Color(Palette.onButton)
      fillColor = Color.white.opacity(0.22)
    } else if case .failed = need {
      textColor = Color(Palette.problem)
      fillColor = Color(Palette.problem).opacity(0.14)
    } else if case .nothing = need {
      textColor = Color(Palette.text)
      fillColor = Color(Palette.on).opacity(0.16)
    } else if case .unsupported = need {
      textColor = Color(Palette.text)
      fillColor = Color(Palette.on).opacity(0.16)
    } else {
      textColor = Color(Palette.accent)
      fillColor = Color(Palette.tint)
    }
    return Text(label)
      .font(.caption2.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.65)
      .foregroundStyle(textColor)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(fillColor, in: .capsule)
  }

  private func readinessLabel(for need: LanguageList.Need) -> String {
    switch need {
    case .nothing, .unsupported:
      String(localized: "Ready offline")
    case .download:
      String(localized: "Needs download")
    case .downloading:
      String(localized: "Downloading")
    case .failed:
      String(localized: "Download failed")
    }
  }

  /// Room for one more, drawn as such: three places say that three is the most.
  private func place(_ index: Int) -> some View {
    let isNext = index == languages.yours.count
    return Button {
      isAdding = true
    } label: {
      Image(systemName: "plus")
        .font(.title2.weight(.semibold))
        .foregroundStyle(Color(Palette.accent))
        .opacity(isNext ? 1 : 0)
        .frame(maxWidth: .infinity, minHeight: textSize.isAccessibilitySize ? 72 : 132)
        .background {
          RoundedRectangle.card.strokeBorder(
            Color(Palette.accent).opacity(isNext ? 0.6 : 0.28),
            style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
        }
        .contentShape(RoundedRectangle.card)
    }
    .buttonStyle(.plain)
    .disabled(!isNext)
    .accessibilityLabel("Add a language")
    .accessibilityHidden(!isNext)
  }

  private var troubles: [String] {
    var seen = Set<String>()
    return languages.yours.compactMap { locale in
      guard case .failed(let problem) = languages.need(of: locale) else { return nil }
      let explanation = problem.explanation
      return seen.insert(explanation).inserted ? explanation : nil
    }
  }

  private func remove(_ locale: Locale) {
    withAnimation(.snappy) { isEditing = false }
    Task { await languages.remove(locale) }
  }
}

extension View {
  @ViewBuilder fileprivate func readinessAccessibilityValue(_ value: String?) -> some View {
    if let value {
      accessibilityValue(Text(value))
    } else {
      self
    }
  }
}

/// Fills up as a language comes in.
struct DownloadRing: View {
  /// Nil when Apple says only that it is on its way.
  let progress: Double?

  var body: some View {
    if let progress {
      ZStack {
        Circle().stroke(lineWidth: 3).opacity(0.25)
        Circle().trim(from: 0, to: max(0.04, progress))
          .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(.linear(duration: 0.3), value: progress)
      }
      .frame(width: 24, height: 24)
      .accessibilityLabel("Downloading")
      .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    } else {
      ProgressView()
    }
  }
}

/// Every other language Apple can write on this iPhone, the iPhone's own first.
private struct AddLanguageView: View {
  private let languages = LanguageList.app
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""
  @State private var isShown = false
  /// The one to come in, while all three places are taken and one has to be given up for it.
  @State private var newcomer: Locale?

  var body: some View {
    let found = found
    let near = search.isEmpty ? found.filter(isOnIPhone) : []
    List {
      if !near.isEmpty {
        Section {
          ForEach(near, id: \.bcp47, content: row)
        } header: {
          Text("On your iPhone").quiet()
        }
      }
      Section {
        ForEach(found.filter { !near.contains($0) }, id: \.bcp47, content: row)
      } header: {
        if !near.isEmpty { Text("All").quiet() }
      }
    }
    .overlay {
      if languages.hasRead, !search.isEmpty, found.isEmpty {
        ContentUnavailableView.search(text: search)
      }
    }
    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
    .autocorrectionDisabled()
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Add a language")
    .navigationBarTitleDisplayMode(.inline)
    .closesForDictation(
      Binding {
        newcomer != nil
      } set: {
        if !$0 { newcomer = nil }
      }
    )
    .onAppear { isShown = true }
    .onDisappear { isShown = false }
  }

  private var found: [Locale] {
    let yours = Set(languages.yours.map(\.bcp47))
    return languages.supported
      .filter { locale in
        !yours.contains(locale.bcp47)
          && (search.isEmpty || locale.nameInApp.localizedStandardContains(search)
            || locale.ownName.localizedStandardContains(search))
      }
      .sorted { $0.nameInApp.localizedStandardCompare($1.nameInApp) == .orderedAscending }
  }

  /// Someone who set their iPhone up in two languages most likely speaks both.
  private func isOnIPhone(_ locale: Locale) -> Bool {
    Locale.preferredLanguages.map(Locale.init(identifier:)).contains {
      $0.language.languageCode == locale.language.languageCode
        && ($0.region == nil || $0.region == locale.region)
    }
  }

  private func row(_ locale: Locale) -> some View {
    let need = languages.need(of: locale)
    return Button {
      if languages.hasRoom { add(locale) } else { newcomer = locale }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: locale.ownName).foregroundStyle(Color(Palette.text))
          if locale.nameInApp != locale.ownName {
            Text(verbatim: locale.nameInApp).font(.footnote)
              .foregroundStyle(Color(Palette.secondaryText))
          }
          if case .failed(let problem) = need {
            Text(problem.explanation).font(.footnote).foregroundStyle(Color(Palette.problem))
          }
        }
        Spacer(minLength: 0)
        Group {
          switch need {
          case .nothing: Image(systemName: "plus")
          case .download, .unsupported: Image(systemName: "arrow.down.circle")
          case .downloading(let progress): DownloadRing(progress: progress)
          case .failed: Image(systemName: "arrow.clockwise.circle")
          }
        }
        .font(.title3)
        .foregroundStyle(Color(Palette.accent))
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .confirmationDialog(
      "Replace which one?",
      isPresented: Binding {
        newcomer == locale
      } set: {
        if !$0 { newcomer = nil }
      },
      titleVisibility: .visible
    ) {
      ForEach(languages.yours, id: \.bcp47) { old in
        Button(old.nameInApp) { add(locale, insteadOf: old) }
      }
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// It downloads when it has to, also when the person leaves this page meanwhile.
  private func add(_ locale: Locale, insteadOf old: Locale? = nil) {
    Task {
      let isInUse = await languages.use(locale, insteadOf: old)
      let isIn = languages.yours.contains { $0.bcp47 == locale.bcp47 }
      if isInUse || isIn && !languages.hasRoom {
        if isShown { dismiss() }
      } else if let problem = languages.problems[locale.bcp47] {
        UIAccessibility.announce(problem.explanation)
      }
    }
  }
}

extension Locale {
  /// The language alone, as its speakers write it, such as "Español".
  var ownShortName: String {
    guard let code = language.languageCode?.identifier,
      let name = localizedString(forLanguageCode: code)
    else { return ownName }
    return name.prefix(1).uppercased(with: self) + name.dropFirst()
  }

  /// Where it is spoken like that, as its speakers write it, such as "España".
  var ownRegion: String? {
    region.flatMap { localizedString(forRegionCode: $0.identifier) }
  }
}

extension DownloadProblem {
  var explanation: String {
    switch self {
    case .offline: String(localized: "No internet connection. Connect and try again.")
    case .noSpace:
      String(localized: "Not enough free space on this iPhone. Make room and try again.")
    case .stalled:
      String(
        localized: "The download is not moving. Check your internet connection and try again.")
    case .other: String(localized: "The download did not finish. Try again later.")
    }
  }
}

#Preview { NavigationStack { LanguageView() } }
