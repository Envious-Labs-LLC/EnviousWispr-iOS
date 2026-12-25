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
  }

  var onClose: (() -> Void)?
  var onInsert: (() -> Void)?

  private let status = UILabel()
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

    let row = UIStackView(arrangedSubviews: [close, status, insert])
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
      if !state.isBusy { UIAccessibility.announce(state.message) }
    }
    close.accessibilityLabel =
      state.isBusy ? String(localized: "Cancel dictation") : String(localized: "Dismiss")
    insert.isHidden = !state.offersInsert
  }
}

extension DictationStrip.State {
  /// Nothing to say while dictation rests: the suggestions show.
  init?(phase: DictationSession.Phase, hasWaitingText: Bool, polishProblem: PolishProblem?) {
    switch phase {
    case .idle where hasWaitingText:
      self.init(message: String(localized: "Your words are ready"), offersInsert: true)
    case .idle:
      guard let polishProblem else { return nil }
      self.init(
        message: String(localized: "Typed without AI polish. \(polishProblem.explanation)"))
    case .starting: self.init(message: String(localized: "Starting"), isBusy: true)
    case .listening: self.init(message: String(localized: "Listening"), isBusy: true)
    case .transcribing: self.init(message: String(localized: "Writing"), isBusy: true)
    case .polishing: self.init(message: String(localized: "Polishing"), isBusy: true)
    case .failed(let problem):
      self.init(message: Self.message(for: problem), offersInsert: hasWaitingText)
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
      String(localized: "Dictation is not available in your language yet")
    case .transcriptionFailed:
      String(localized: "That failed. Tap the microphone to try your words again")
    }
  }
}
