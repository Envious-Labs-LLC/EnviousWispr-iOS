import EnviousWisprCore
import SwiftUI

/// Controls whether the keyboard saves names fixed after dictation and resets learned blocks.
struct SelfLearningView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private let settingsStore: LearningSettingsStore?
  private let learning: DictionaryLearning?

  @State private var settings: LearningSettings
  @State private var summary: DictionaryLearning.MemorySummary
  @State private var isConfirmingReset = false
  @State private var didReset = false
  @State private var problem: String?

  init() {
    let settingsStore = LearningSettingsStore(appGroup: appGroup)
    let learning = CustomDictionaryStore(appGroup: appGroup).map {
      DictionaryLearning(store: $0)
    }
    self.settingsStore = settingsStore
    self.learning = learning
    _settings = State(initialValue: settingsStore?.read() ?? LearningSettings())
    _summary = State(
      initialValue: learning?.memorySummary()
        ?? DictionaryLearning.MemorySummary(blockedCount: 0, seenOnceCount: 0))
  }

  var body: some View {
    Form {
      if let problem {
        Text(problem)
          .foregroundStyle(Color(Palette.problem))
          .listRowBackground(Color(Palette.surface))
      }

      Section {
        learningToggle
      } footer: {
        Text(
          "Needs Allow Full Access on the keyboard. Words it saves appear in Dictionary, and you can delete them there at any time."
        )
        .quiet()
      }
      .listRowBackground(Color(Palette.surface))

      Section {
        Button("Reset learned blocks", role: .destructive) {
          didReset = false
          problem = nil
          isConfirmingReset = true
        }
        .foregroundStyle(
          summary.hasStoredMemory ? Color(Palette.problem) : Color(Palette.secondaryText)
        )
        .disabled(!summary.hasStoredMemory)
        .accessibilityIdentifier("Reset learned blocks")
      } footer: {
        resetFooter.quiet()
      }
      .listRowBackground(Color(Palette.surface))
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Words it learns")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem ?? (didReset ? String(localized: "Learned blocks reset") : nil))
    .alert("Reset learned blocks?", isPresented: $isConfirmingReset) {
      Button("Reset learned blocks", role: .destructive) {
        resetMemory()
      }
      .accessibilityIdentifier("Confirm reset learned blocks")
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Fixes you undid before can be learned again. Your dictionary words will not be deleted."
      )
    }
    .onAppear { refresh() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
  }

  @ViewBuilder private var learningToggle: some View {
    let words = VStack(alignment: .leading, spacing: 3) {
      Text("Learn words I fix").foregroundStyle(Color(Palette.text))
      Text("Saves names you fix after dictating on the keyboard.")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
    }
    .padding(.vertical, 4)
    let isOn = Binding(get: { settings.isOn }, set: { save($0) })
    let toggle = Toggle(isOn: isOn) { words }
      .tint(Color(Palette.on))
      .accessibilityIdentifier("Learn words I fix")
    if textSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 8) {
        words.accessibilityHidden(true)
        toggle.labelsHidden()
      }
    } else {
      toggle
    }
  }

  private var resetFooter: Text {
    if didReset {
      return Text("Learned blocks reset. Your dictionary words were kept.")
    }
    if summary.hasStoredMemory {
      return Text(
        "After two Undos of the same fix, the keyboard stops learning it. Resetting clears saved correction and Undo notes so fixes can be learned again. Your dictionary words are kept."
      )
    }
    return Text(
      "No learned blocks or Undo notes are saved right now. Your saved dictionary words are always kept."
    )
  }

  private func refresh() {
    if let settingsStore {
      settings = settingsStore.read()
    }
    if let learning {
      summary = learning.memorySummary()
    }
  }

  private func save(_ isOn: Bool) {
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      let next = LearningSettings(isOn: isOn)
      try settingsStore.write(next)
      settings = next
      didReset = false
      problem = nil
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }

  private func resetMemory() {
    do {
      guard let learning else { throw CocoaError(.fileNoSuchFile) }
      try learning.clearMemory()
      summary = learning.memorySummary()
      didReset = true
      problem = nil
    } catch {
      problem = String(localized: "Could not reset. Try again.")
    }
  }
}

#Preview { NavigationStack { SelfLearningView() } }
