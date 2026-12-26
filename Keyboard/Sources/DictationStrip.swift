import EnviousWisprDictation
import UIKit

/// What dictation says above the keys, in the suggestions' place, with a button to stop or
/// dismiss it and one for words that wait. It decides nothing.
final class DictationStrip: UIView {
  struct State: Equatable {
    var message: String
    /// What the cross does: end the dictation, or put the message away.
    var isBusy = false
    var offersInsert = false
    /// False for a note about the app's dictation, which the cross cannot end.
    var hasClose = true
    var language: LanguageSwitch?
    /// False for what VoiceOver has been told already.
    var isSpoken = true
  }

  var onClose: (() -> Void)?
  var onInsert: (() -> Void)?
  var onLanguage: (() -> Void)?

  private let status = UILabel()
  private let language = UIButton(configuration: .gray())
  private let close = UIButton(configuration: .plain())
  private let insert = UIButton(configuration: .filled())

  init() {
    super.init(frame: .zero)
    // As high as the suggestions it stands in for, so its text cannot grow, like the letters below.
    maximumContentSizeCategory = .large
    status.font = .systemFont(ofSize: 15, weight: .medium)
    status.textColor = .label
    status.textAlignment = .center
    status.numberOfLines = 2
    status.adjustsFontSizeToFitWidth = true
    status.minimumScaleFactor = 0.8
    status.accessibilityIdentifier = "status"

    close.configuration?.image = UIImage(
      systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
    close.configuration?.baseForegroundColor = .label
    close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)

    insert.configuration?.title = String(localized: "Insert")
    insert.configuration?.cornerStyle = .capsule
    insert.configuration?.buttonSize = .small
    insert.configuration?.baseBackgroundColor = Palette.accent
    insert.configuration?.baseForegroundColor = Palette.onAccent
    insert.setContentCompressionResistancePriority(.required, for: .horizontal)
    insert.setContentHuggingPriority(.required, for: .horizontal)
    insert.addAction(UIAction { [weak self] _ in self?.onInsert?() }, for: .touchUpInside)

    language.configuration?.cornerStyle = .capsule
    language.configuration?.buttonSize = .small
    language.configuration?.baseForegroundColor = .label
    // Tappable over the whole height of the strip, and drawn smaller.
    language.configuration?.background.backgroundInsets = NSDirectionalEdgeInsets(
      top: 6, leading: 0, bottom: 6, trailing: 0)
    language.configuration?.titleLineBreakMode = .byTruncatingTail
    language.setContentCompressionResistancePriority(.required - 1, for: .horizontal)
    language.setContentHuggingPriority(.required, for: .horizontal)
    language.accessibilityIdentifier = "language"
    language.isHidden = true
    language.addAction(UIAction { [weak self] _ in self?.onLanguage?() }, for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [close, status, language, insert])
    row.alignment = .center
    row.spacing = 4
    row.frame = bounds
    row.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(row)
    // The message gets all the width the buttons leave.
    status.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
    // The strip has no width until the keyboard is laid out.
    let width = close.widthAnchor.constraint(equalToConstant: 44)
    width.priority = .required - 1
    width.isActive = true
    for size in [
      language.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
      language.heightAnchor.constraint(equalTo: row.heightAnchor),
    ] {
      size.priority = .required - 1
      size.isActive = true
    }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  /// Nil while the strip is away, so that a message which comes back is read again.
  func show(_ state: State?) {
    guard let state else {
      status.text = nil
      return
    }
    if status.text != state.message {
      status.text = state.message
      // Nobody using VoiceOver would otherwise know. Never while recording: it would be heard.
      if !state.isBusy, state.isSpoken { UIAccessibility.announce(state.message) }
    }
    close.accessibilityLabel =
      state.isBusy ? String(localized: "Cancel dictation") : String(localized: "Dismiss")
    close.isHidden = !state.hasClose
    insert.isHidden = !state.offersInsert
    language.isHidden = state.language == nil
    // Set only when it changes: this runs several times a second while the keyboard listens.
    if let choice = state.language, language.configuration?.title != choice.title {
      language.configuration?.title = choice.title
      language.accessibilityLabel = choice.spokenName
    }
  }
}

extension DictationStrip.State {
  /// Nothing to say while dictation rests: the suggestions show.
  init?(
    phase: DictationSession.Phase, hasWaitingText: Bool, polishProblem: PolishProblem?,
    timeLimit: DictationSession.TimeLimit?, outside: OutsideNote?
  ) {
    func limited(_ message: String) -> String { LimitWording.before(message, timeLimit) }
    // What the app is doing now comes before what this keyboard has left to say.
    switch (phase, outside) {
    case (.idle, .some(let note)), (.failed, .some(let note)):
      let message =
        switch note {
        case .dictating(dueHere: true):
          String(localized: "Dictating. Your words will appear here")
        case .dictating(dueHere: false):
          String(localized: "Dictating. Your words will wait for Insert")
        case .writing: String(localized: "Writing")
        }
      // Not spoken: the app's microphone would hear it.
      self.init(message: message, isBusy: true, hasClose: false)
      return
    default: break
    }
    switch phase {
    case .idle where hasWaitingText:
      self.init(
        message: limited(String(localized: "Your words are ready")), offersInsert: true)
    case .idle:
      if let polishProblem {
        // Both do not fit, so the limit takes the place of why polish failed.
        self.init(
          message: timeLimit == .reached
            ? limited(String(localized: "Typed without AI polish."))
            : String(localized: "Typed without AI polish. \(polishProblem.explanation)"))
      } else if timeLimit == .reached {
        // Spoken as the microphone went off.
        self.init(message: LimitWording.reached, isSpoken: false)
      } else {
        return nil
      }
    case .starting: self.init(message: String(localized: "Starting"), isBusy: true)
    case .listening:
      self.init(
        message: timeLimit == .near ? LimitWording.near : String(localized: "Listening"),
        isBusy: true)
    case .transcribing:
      self.init(message: limited(String(localized: "Writing")), isBusy: true)
    case .polishing:
      self.init(message: limited(String(localized: "Polishing")), isBusy: true)
    case .failed(let problem):
      self.init(message: limited(Self.message(for: problem)), offersInsert: hasWaitingText)
    }
  }

  static let needsFullAccess = Self(
    message: String(localized: "Turn on Allow Full Access in Settings to dictate"))

  private static func message(for problem: DictationSession.Problem) -> String {
    switch problem {
    case .cannotRecord:
      String(localized: "Cannot record here. Dictate in the EnviousWispr app")
    case .notEnoughMemory:
      String(localized: "Not enough memory. Dictate in the EnviousWispr app")
    case .microphoneRefused: String(localized: "Allow the microphone in the EnviousWispr app")
    case .microphoneSilent:
      String(localized: "The microphone did not start. Tap it to try again")
    case .nothingHeard: String(localized: "Nothing heard. Tap the microphone to try again")
    case .languageNotReady:
      String(localized: "Open the EnviousWispr app to download your language")
    case .languageNotSupported:
      String(localized: "This language is not supported. Choose another in EnviousWispr")
    case .transcriptionFailed:
      String(localized: "That failed. Tap the microphone to try your words again")
    }
  }
}
