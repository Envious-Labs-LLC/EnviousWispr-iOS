import AppIntents
import SwiftUI
import WidgetKit

@main struct EnviousWisprWidgets: WidgetBundle {
  var body: some Widget {
    VoiceNoteWidget()
    DictateControl()
    DictationActivityWidget()
  }
}

/// Reads the current dictation phase from the App Group for Control Center and Action Button.
nonisolated struct DictateControlProvider: ControlValueProvider, Sendable {
  var previewValue: DictationControlState.Presentation { .idle }

  func currentValue() async throws -> DictationControlState.Presentation {
    DictationControlState.read().presentation(at: .now)
  }
}

/// For Control Center, the Lock Screen and the Action button.
struct DictateControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(
      kind: DictationControlState.kind, provider: DictateControlProvider()
    ) { value in
      ControlWidgetButton(action: DictateIntent(finishOnly: value.isActive)) {
        Label(value.title, systemImage: value.symbol)
      }
      .tint(value.isActive ? Color(Palette.accent) : nil)
    }
    .displayName("Dictate")
    .description("Tap to start, tap again to finish.")
  }
}
