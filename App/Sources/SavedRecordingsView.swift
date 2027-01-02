import EnviousWisprCore
import SwiftUI

/// Opt-in controls for retaining finished dictation audio on this iPhone for playback in History.
struct SavedRecordingsView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private let settingsStore: SavedRecordingsSettingsStore?

  @State private var settings: SavedRecordingsSettings
  @State private var usedBytes: Int64 = 0
  @State private var isConfirmingToggleOff = false
  @State private var isConfirmingFreeSpace = false
  @State private var isWorking = false
  @State private var problem: String?
  @State private var statusAnnouncement: String?

  init() {
    let store = SavedRecordingsSettingsStore(appGroup: appGroup)
    self.settingsStore = store
    _settings = State(initialValue: store?.read() ?? SavedRecordingsSettings())
  }

  private var usageFraction: Double {
    let cap = max(1, settings.storageCap.bytes)
    return min(max(Double(usedBytes) / Double(cap), 0), 1)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        enableCard
        policyCard
        storageCard
        Text(
          "Audio stays on this iPhone. EnviousWispr asks iOS to leave saved recordings out of backups."
        )
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Saved recordings")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem ?? statusAnnouncement)
    .confirmationDialog(
      "Delete existing recordings too?",
      isPresented: $isConfirmingToggleOff,
      titleVisibility: .visible
    ) {
      Button("Delete recordings", role: .destructive) {
        turnOff(deleteExisting: true)
      }
      .accessibilityIdentifier("Delete recordings")
      Button("Keep until they expire") {
        turnOff(deleteExisting: false)
      }
      .accessibilityIdentifier("Keep until they expire")
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("New dictations will not save audio.")
    }
    .closesForDictation($isConfirmingToggleOff)
    .alert("Delete saved recordings?", isPresented: $isConfirmingFreeSpace) {
      Button("Delete recordings", role: .destructive) {
        freeUpSpace()
      }
      .accessibilityIdentifier("Confirm free up space")
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your text stays in History.")
    }
    .closesForDictation($isConfirmingFreeSpace)
    .onAppear {
      Task { await refresh() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        Task { await refresh() }
      }
    }
  }

  private var enableCard: some View {
    Card(spacing: 8) {
      let words = VStack(alignment: .leading, spacing: 3) {
        Text("Save recordings")
          .font(.headline)
          .foregroundStyle(Color(Palette.text))
        Text("Keep finished dictation audio so you can listen again in History.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
      }
      let isOn = Binding(
        get: { settings.isEnabled },
        set: { handleToggle($0) }
      )
      let toggle = Toggle(isOn: isOn) { words }
        .tint(Color(Palette.on))
        .disabled(isWorking)
        .accessibilityIdentifier("Save recordings")
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 10) {
          words.accessibilityHidden(true)
          toggle.labelsHidden()
        }
      } else {
        toggle
      }
      if let problem {
        Text(problem)
          .font(.footnote)
          .foregroundStyle(Color(Palette.problem))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var policyCard: some View {
    Card(spacing: 14) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Keep for")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.text))
        Menu {
          ForEach(SavedRecordingRetention.allCases) { option in
            Button {
              selectRetention(option)
            } label: {
              Text(option.title)
              if settings.retention == option {
                Image(systemName: "checkmark")
              }
            }
          }
        } label: {
          menuLabel(settings.retention.title)
        }
        .disabled(isWorking)
        .accessibilityLabel("Keep for")
        .accessibilityValue(settings.retention.title)
        .accessibilityIdentifier("Keep for")
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Limit")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color(Palette.text))
        Menu {
          ForEach(SavedRecordingStorageCap.allCases) { option in
            Button {
              selectStorageCap(option)
            } label: {
              Text(option.title)
              if settings.storageCap == option {
                Image(systemName: "checkmark")
              }
            }
          }
        } label: {
          menuLabel(settings.storageCap.title)
        }
        .disabled(isWorking)
        .accessibilityLabel("Limit")
        .accessibilityValue(settings.storageCap.title)
        .accessibilityIdentifier("Limit")
      }
    }
  }

  private var storageCard: some View {
    Card(spacing: 12) {
      Text(
        "Using \(Self.formatBytes(usedBytes)) of \(Self.formatBytes(settings.storageCap.bytes))"
      )
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Color(Palette.text))
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("savedRecordings.usage")

      ProgressView(value: usageFraction)
        .tint(Color(usageFraction >= 0.9 ? Palette.problem : Palette.accent))
        .accessibilityHidden(true)

      Button(role: .destructive) {
        isConfirmingFreeSpace = true
      } label: {
        Text("Free up space")
          .font(.subheadline.weight(.semibold))
          .frame(maxWidth: .infinity, minHeight: 44)
          .contentShape(.rect)
      }
      .foregroundStyle(
        usedBytes > 0 ? Color(Palette.problem) : Color(Palette.secondaryText)
      )
      .disabled(usedBytes == 0 || isWorking)
      .accessibilityIdentifier("Free up space")
    }
  }

  private func menuLabel(_ value: String) -> some View {
    HStack {
      Text(value)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(Palette.text))
        .multilineTextAlignment(.leading)
      Spacer(minLength: 8)
      Image(systemName: "chevron.up.chevron.down")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color(Palette.accent))
        .accessibilityHidden(true)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
    .contentShape(.rect)
  }

  private func handleToggle(_ next: Bool) {
    guard next != settings.isEnabled else { return }
    if !next && usedBytes > 0 {
      isConfirmingToggleOff = true
      return
    }
    saveEnabled(next)
  }

  private func saveEnabled(_ isEnabled: Bool) {
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      settings = try settingsStore.save(isEnabled: isEnabled)
      problem = nil
      Task { await refresh() }
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }

  private func turnOff(deleteExisting: Bool) {
    guard !isWorking else { return }
    if !deleteExisting {
      saveEnabled(false)
      return
    }
    isWorking = true
    Task {
      defer { isWorking = false }
      do {
        guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
        try await Self.deleteAllDeliveredAudio(in: appGroup)
        settings = try settingsStore.save(isEnabled: false)
        usedBytes = await Self.measureUsage(in: appGroup)
        problem = nil
        statusAnnouncement = String(localized: "Saved recordings deleted")
      } catch {
        problem = String(localized: "Could not delete recordings. Try again.")
      }
    }
  }

  private func selectRetention(_ next: SavedRecordingRetention) {
    guard next != settings.retention else { return }
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      settings = try settingsStore.save(retention: next)
      problem = nil
      Task { await refresh(purgeFirst: true) }
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }

  private func selectStorageCap(_ next: SavedRecordingStorageCap) {
    guard next != settings.storageCap else { return }
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      settings = try settingsStore.save(storageCap: next)
      problem = nil
      Task { await refresh(purgeFirst: true) }
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }

  private func freeUpSpace() {
    guard !isWorking else { return }
    isWorking = true
    Task {
      defer { isWorking = false }
      do {
        try await Self.deleteAllDeliveredAudio(in: appGroup)
        usedBytes = await Self.measureUsage(in: appGroup)
        problem = nil
        statusAnnouncement = String(localized: "Saved recordings deleted")
      } catch {
        problem = String(localized: "Could not delete recordings. Try again.")
      }
    }
  }

  private func refresh(purgeFirst: Bool = false) async {
    if let settingsStore {
      settings = settingsStore.read()
    }
    if purgeFirst {
      await Self.purgeExpired(in: appGroup)
    }
    usedBytes = await Self.measureUsage(in: appGroup)
  }

  private static func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .binary
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: bytes)
  }

  @concurrent private static func measureUsage(in appGroup: String) async -> Int64 {
    DictationStore(appGroup: appGroup)?.savedAudioUsage() ?? 0
  }

  @concurrent private static func purgeExpired(in appGroup: String) async {
    _ = try? DictationStore(appGroup: appGroup)?.purgeExpired()
  }

  @concurrent private static func deleteAllDeliveredAudio(in appGroup: String) async throws {
    guard let store = DictationStore(appGroup: appGroup) else {
      throw CocoaError(.fileNoSuchFile)
    }
    _ = try store.deleteAllDeliveredAudio()
  }
}

extension SavedRecordingRetention {
  fileprivate var title: String {
    switch self {
    case .oneDay: String(localized: "1 day")
    case .sevenDays: String(localized: "7 days")
    case .thirtyDays: String(localized: "30 days")
    case .untilDeleted: String(localized: "Until I delete")
    }
  }
}

extension SavedRecordingStorageCap {
  fileprivate var title: String {
    switch self {
    case .mb100: String(localized: "100 MB")
    case .mb256: String(localized: "256 MB")
    case .mb512: String(localized: "512 MB")
    }
  }
}

#Preview { NavigationStack { SavedRecordingsView() } }
