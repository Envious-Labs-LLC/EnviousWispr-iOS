import EnviousWisprDictation
import SwiftUI

/// Dictation in the app itself, for when the keyboard cannot record or is not wanted.
struct DictateCard: View {
  private let dictation = AppDictation.shared
  private var session: DictationSession { dictation.session }

  var body: some View {
    Card {
      Text("Dictate without the keyboard").font(.headline).accessibilityAddTraits(.isHeader)
      Text(
        "Your words go to the clipboard, and the EnviousWispr keyboard offers to insert them. To start from anywhere, add EnviousWispr to Control Center or the Action button."
      )
      .font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      // Side by side when they fit: a small iPhone or large text has no room for all of them.
      ViewThatFits(in: .horizontal) {
        // At their own widths: an `HStack` left to itself squeezes the first one.
        HStack(spacing: 12) { buttons }.fixedSize(horizontal: true, vertical: false)
        VStack(alignment: .leading, spacing: 12) { buttons }
      }
      if let status {
        Text(status)
          .font(.subheadline)
          .accessibilityIdentifier("dictation status")
      }
      if let words = dictation.words {
        Text(words)
          .textSelection(.enabled)
          .accessibilityIdentifier("dictated words")
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(12)
          .background(Color(Palette.background), in: .rect(cornerRadius: 12))
      }
    }
    .announcing(outcome)
  }

  @ViewBuilder private var buttons: some View {
    Button(action: toggle) { Label(action, systemImage: icon) }
      .buttonStyle(.borderedProminent)
      .foregroundStyle(Color(Palette.onAccent))
      .disabled(session.isWriting)
      // Or the microphone hears VoiceOver.
      .accessibilityAddTraits(session.isRecording ? [] : .startsMediaSession)
    if session.isRecording || session.isWriting {
      Button("Cancel", action: dictation.cancel)
    } else if session.unfinishedAudio != nil {
      Button("Keep in History", action: dictation.cancel)
    }
    if let language = dictation.languageSwitch {
      Button(language.title, action: dictation.switchLanguage)
        .buttonStyle(.bordered)
        .accessibilityLabel(language.spokenName)
        .accessibilityIdentifier("language")
    }
  }

  /// Nothing while it records, because the microphone would hear it. That also leaves the warning
  /// before the limit unspoken: the buzz and the text carry it.
  private var outcome: String? {
    switch session.phase {
    case .idle, .failed: status
    case .starting, .listening: nil
    // The microphone is off.
    case .transcribing, .polishing: session.timeLimit == .reached ? LimitWording.reached : nil
    }
  }

  private var action: LocalizedStringKey {
    if session.isRecording { return "Finish" }
    return session.unfinishedAudio == nil ? "Dictate" : "Try again"
  }

  private var icon: String { session.isRecording ? "stop.fill" : "mic.fill" }

  private var status: String? {
    func limited(_ message: String) -> String { LimitWording.before(message, session.timeLimit) }
    switch session.phase {
    case .idle:
      guard dictation.words != nil else { return nil }
      // Where the words are waiting is no news once the keyboard has typed them.
      let place =
        dictation.isInserted
        ? nil
        : dictation.isCopied
          ? String(localized: "Copied to the clipboard.")
          : String(localized: "Ready to insert from the keyboard.")
      let rest = [place, dictation.note].compactMap(\.self).joined(separator: " ")
      if !rest.isEmpty { return limited(rest) }
      return session.timeLimit == .reached ? "\(LimitWording.reached)." : nil
    case .starting: return String(localized: "Starting")
    case .listening:
      return session.timeLimit == .near ? LimitWording.near : String(localized: "Listening")
    case .transcribing: return limited(String(localized: "Writing"))
    case .polishing: return limited(String(localized: "Polishing"))
    case .failed(let problem): return limited(problem.explanation)
    }
  }

  private func toggle() { Task { try? await dictation.toggle() } }
}
