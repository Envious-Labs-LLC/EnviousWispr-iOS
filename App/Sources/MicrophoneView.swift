import AVFAudio
import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Lets the user pin a preferred microphone for app, Action button, Control Center, and widget
/// recordings, or leave selection on Automatic.
struct MicrophoneView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase

  private let store = MicrophonePreferenceStore(appGroup: appGroup)
  @State private var preference: AudioInputPreference = .automatic
  @State private var discovery = AudioInputDiscovery {
    AppDictation.shared.session.isRecording
  }
  @State private var problem: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if let problem {
          Card(spacing: 6) {
            Text(problem)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        choicesCard
        scopeCard
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Microphone")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem)
    .onAppear {
      refreshPreference()
      discovery.beginDiscovery()
    }
    .onDisappear {
      discovery.endDiscovery()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refreshPreference()
        discovery.beginDiscovery()
      } else if phase == .background {
        discovery.endDiscovery()
      }
    }
  }

  private var choicesCard: some View {
    let inputs = discovery.availableInputs
    let missingPinned: (uid: String, displayName: String, portKind: AudioInputPortKind)? =
      if case .pinned(let uid, let displayName, let portKind) = preference,
        AudioInputRouting.resolveTargetUID(for: preference, availableInputs: inputs) == nil
      {
        (uid, displayName, portKind)
      } else {
        nil
      }

    return Card(spacing: 0) {
      automaticRow

      if let missingPinned {
        divider
        disconnectedPinnedRow(
          displayName: missingPinned.displayName,
          portKind: missingPinned.portKind
        )
      }

      ForEach(inputs) { input in
        divider
        inputRow(input)
      }
    }
  }

  private var automaticRow: some View {
    let isChosen = preference.isAutomatic
    return Button {
      select(.automatic)
    } label: {
      rowContent(
        symbol: "waveform",
        title: Text("Automatic"),
        subtitle: Text("Follow iOS active microphone"),
        badge: nil,
        isChosen: isChosen
      )
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("mic.option.automatic")
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }

  private func disconnectedPinnedRow(
    displayName: String,
    portKind: AudioInputPortKind
  ) -> some View {
    rowContent(
      symbol: portKind.symbolName,
      title: Text(verbatim: displayName),
      subtitle: Text("Using iPhone default until it reconnects"),
      badge: "Not connected",
      isChosen: true
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("mic.option.disconnected")
    .accessibilityAddTraits(.isSelected)
  }

  private func inputRow(_ input: AudioInputDescriptor) -> some View {
    let isChosen = preference.pinnedUID == input.uid
    return Button {
      select(
        .pinned(uid: input.uid, displayName: input.displayName, portKind: input.portKind))
    } label: {
      rowContent(
        symbol: input.portKind.symbolName,
        title: Text(verbatim: input.displayName),
        subtitle: Text(input.portKind.label),
        badge: input.isActiveRoute ? "Active" : nil,
        isChosen: isChosen
      )
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("mic.option.\(input.uid)")
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }

  private func rowContent(
    symbol: String,
    title: Text,
    subtitle: Text,
    badge: LocalizedStringKey?,
    isChosen: Bool
  ) -> some View {
    HStack(spacing: CardSymbol.gap) {
      if CardSymbol.inset(in: textSize) > 0 {
        CardSymbol(name: symbol)
      }
      VStack(alignment: .leading, spacing: 3) {
        if textSize.isAccessibilitySize {
          title
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
            .fixedSize(horizontal: false, vertical: true)
          if let badge {
            Chip(text: badge)
          }
        } else {
          HStack(spacing: 8) {
            title
              .font(.headline)
              .foregroundStyle(Color(Palette.text))
              .fixedSize(horizontal: false, vertical: true)
            if let badge {
              Chip(text: badge)
            }
          }
        }
        subtitle
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      ChoiceMark(isChosen: isChosen)
    }
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
    .contentShape(.rect)
  }

  private var scopeCard: some View {
    Card(spacing: 6) {
      Group {
        if UIDevice.hasActionButton {
          Text(
            "Applies to recordings from the app, Action button, Control Center, and widgets."
          )
        } else {
          Text("Applies to recordings from the app, Control Center, and widgets.")
        }
      }
      .font(.subheadline)
      .foregroundStyle(Color(Palette.secondaryText))
      .fixedSize(horizontal: false, vertical: true)

      Text("Keyboard dictation always follows iOS's active microphone.")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var divider: some View {
    Divider()
      .overlay(Color(Palette.line))
      .padding(.vertical, 4)
  }

  private func refreshPreference() {
    do {
      preference = try store.read()
      problem = nil
    } catch {
      preference = .automatic
      problem = String(localized: "Could not load your saved microphone.")
    }
  }

  private func select(_ next: AudioInputPreference) {
    guard next != preference else { return }
    do {
      try store.write(next)
      preference = next
      problem = nil
      if AppDictation.shared.session.isRecording {
        AudioInputRouting.applyPreferredInput(preference: next)
      }
    } catch {
      problem = String(localized: "Could not save. Try again.")
    }
  }
}

extension AudioInputPortKind {
  fileprivate var symbolName: String {
    switch self {
    case .builtIn: "iphone"
    case .bluetooth: "headphones"
    case .wired: "headphones"
    case .usb: "cable.connector"
    case .other: "mic"
    }
  }

  fileprivate var label: LocalizedStringResource {
    switch self {
    case .builtIn: "iPhone mic"
    case .bluetooth: "Bluetooth"
    case .wired: "Wired headset"
    case .usb: "USB mic"
    case .other: "External mic"
    }
  }
}

#Preview { NavigationStack { MicrophoneView() } }
