import EnviousWisprCore
import SwiftUI
import UIKit

/// Inspect, copy, export, or clear privacy-safe local diagnostic metadata.
struct DiagnosticLogView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private let settingsStore: DiagnosticLogSettingsStore?
  private let logStore: DiagnosticLogStore?

  @State private var isEnabled: Bool
  @State private var entries: [DiagnosticLogEntry] = []
  @State private var totalBytes = 0
  @State private var didCopy = false
  @State private var statusAnnouncement: String?
  @State private var problem: String?

  private static let maxPreviewEntries = 80

  #if targetEnvironment(simulator)
    /// Seeds two sample non-PII entries once per launch when a UI test requests populated rows.
    private static let seedOnceIfAsked: Void = {
      guard UserDefaults.standard.bool(forKey: "simulatorSeedDiagnosticLog") else { return }
      guard let settings = DiagnosticLogSettingsStore(appGroup: appGroup),
        let store = DiagnosticLogStore(appGroup: appGroup)
      else { return }
      try? settings.setEnabled(true)
      let now = Date()
      try? store.append(
        DiagnosticLogEntry(
          ts: now.addingTimeInterval(-1.2),
          process: .app,
          subsystem: .speech,
          event: .asrFinished,
          metrics: DiagnosticMetrics(durationMs: 640)
        )
      )
      try? store.append(
        DiagnosticLogEntry(
          ts: now.addingTimeInterval(-0.4),
          process: .keyboard,
          subsystem: .eg1,
          event: .eg1Loaded,
          metrics: DiagnosticMetrics(freeMB: 132, footprintMB: 28)
        )
      )
    }()
  #endif

  init() {
    #if targetEnvironment(simulator)
      _ = Self.seedOnceIfAsked
    #endif
    let settingsStore = DiagnosticLogSettingsStore(appGroup: appGroup)
    let logStore = DiagnosticLogStore(appGroup: appGroup)
    self.settingsStore = settingsStore
    self.logStore = logStore
    _isEnabled = State(initialValue: settingsStore?.isEnabled ?? false)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let problem {
          Card {
            Text(problem)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        toggleCard

        if isEnabled || !entries.isEmpty {
          actionsCard
        }

        if entries.isEmpty {
          emptyCard
        } else {
          entriesSection
        }
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Diagnostic log")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem ?? statusAnnouncement)
    .task(id: didCopy) {
      guard didCopy else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { didCopy = false }
    }
    .onAppear { refresh() }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
  }

  private var toggleCard: some View {
    Card(spacing: 10) {
      let words = VStack(alignment: .leading, spacing: 4) {
        Text("Save diagnostic log")
          .font(.body.weight(.semibold))
          .foregroundStyle(Color(Palette.text))
        Text("Off by default. Saves timing, memory, and error codes only.")
          .font(.footnote)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
      }
      let binding = Binding(
        get: { isEnabled },
        set: { setLogging($0) }
      )
      let toggle = Toggle(isOn: binding) { words }
        .tint(Color(Palette.on))
        .frame(minHeight: 44)
        .accessibilityIdentifier("Save diagnostic log")

      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 8) {
          words.accessibilityHidden(true)
          toggle.labelsHidden()
        }
      } else {
        toggle
      }

      Text(
        "Never saves your words, audio, or keys. Turning this off deletes saved log entries on this iPhone."
      )
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var actionsCard: some View {
    Card(spacing: 4) {
      Button {
        copyLog()
      } label: {
        HStack {
          Text(didCopy ? "Log copied" : "Copy log")
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.accent)
            )
          Spacer(minLength: 8)
          Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.accent)
            )
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .disabled(entries.isEmpty)
      .accessibilityIdentifier("Copy log")

      Divider().overlay(Color(Palette.line))

      ShareLink(
        item: exportedNDJSON,
        preview: SharePreview("EnviousWispr diagnostic log")
      ) {
        HStack {
          Text("Export log")
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.accent)
            )
          Spacer(minLength: 8)
          Image(systemName: "square.and.arrow.up")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.accent)
            )
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .disabled(entries.isEmpty)
      .accessibilityIdentifier("Export log")

      Divider().overlay(Color(Palette.line))

      Button(role: .destructive) {
        clearLog()
      } label: {
        HStack {
          Text("Clear log")
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.problem)
            )
          Spacer(minLength: 8)
          Image(systemName: "trash")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(
              Color(entries.isEmpty ? Palette.secondaryText : Palette.problem)
            )
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .disabled(entries.isEmpty)
      .accessibilityIdentifier("Clear log")
    }
  }

  private var emptyCard: some View {
    Card(spacing: 8) {
      HStack(alignment: .top, spacing: CardSymbol.gap) {
        if CardSymbol.inset(in: textSize) > 0 {
          CardSymbol(name: isEnabled ? "doc.text.magnifyingglass" : "hand.raised")
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(isEnabled ? "No entries yet" : "Logging is off")
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
            .accessibilityAddTraits(.isHeader)
          Text(
            isEnabled
              ? "Events appear here after you dictate or use the keyboard."
              : "Turn on Save diagnostic log above to record events on this iPhone."
          )
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var entriesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Recent entries (\(entries.count))")
          .font(.subheadline.weight(.semibold))
          .quiet()
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 8)
        Text(formattedTotalSize)
          .font(.footnote)
          .quiet()
      }
      .padding(.horizontal, 6)

      Card(spacing: 10) {
        let preview = Array(entries.reversed().prefix(Self.maxPreviewEntries))
        ForEach(Array(preview.enumerated()), id: \.offset) { index, entry in
          if index > 0 {
            Divider().overlay(Color(Palette.line))
          }
          Text(DiagnosticLogStore.formatSummaryLine(entry))
            .font(.footnote.monospaced())
            .foregroundStyle(Color(entry.problem == nil ? Palette.text : Palette.problem))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
        if entries.count > Self.maxPreviewEntries {
          Divider().overlay(Color(Palette.line))
          Text(
            "Showing the latest \(Self.maxPreviewEntries) of \(entries.count) entries. Copy or export for all."
          )
          .font(.footnote)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private var exportedNDJSON: String {
    DiagnosticLogStore.formatNDJSON(entries)
  }

  private var formattedTotalSize: String {
    ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
  }

  private func refresh() {
    DiagnosticLog.flush()
    isEnabled = settingsStore?.isEnabled ?? false
    if let logStore {
      entries = logStore.readEntries()
      totalBytes = logStore.totalBytes()
    } else {
      entries = []
      totalBytes = 0
    }
  }

  private func setLogging(_ enabled: Bool) {
    do {
      guard let settingsStore else { throw CocoaError(.fileNoSuchFile) }
      try settingsStore.setEnabled(enabled)
      isEnabled = enabled
      problem = nil
      didCopy = false
      if !enabled {
        entries = []
        totalBytes = 0
        statusAnnouncement = String(localized: "Diagnostic log turned off and cleared")
      } else {
        refresh()
        statusAnnouncement = String(localized: "Diagnostic log turned on")
      }
    } catch {
      problem = String(localized: "Could not update diagnostic log. Try again.")
    }
  }

  private func copyLog() {
    guard !entries.isEmpty else { return }
    UIPasteboard.general.string = exportedNDJSON
    didCopy = true
    statusAnnouncement = String(localized: "Diagnostic log copied")
  }

  private func clearLog() {
    do {
      guard let logStore else { throw CocoaError(.fileNoSuchFile) }
      DiagnosticLog.flush()
      try logStore.purgeAll()
      entries = []
      totalBytes = 0
      didCopy = false
      problem = nil
      statusAnnouncement = String(localized: "Diagnostic log cleared")
    } catch {
      problem = String(localized: "Could not clear diagnostic log. Try again.")
    }
  }
}

#Preview { NavigationStack { DiagnosticLogView() } }
