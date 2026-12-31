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

/// For Control Center, the Lock Screen and the Action button.
struct DictateControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "com.enviouswispr.ios.dictate") {
      ControlWidgetButton(action: DictateIntent()) { Label("Dictate", systemImage: "mic.fill") }
    }
    .displayName("Dictate")
    .description("Tap to start, tap again to finish.")
  }
}
