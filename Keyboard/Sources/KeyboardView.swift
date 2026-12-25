import EnviousWisprDictation
import UIKit

/// The keyboard's face. It draws the state it is given and reports taps; it decides nothing.
final class KeyboardView: UIView {
  struct State: Equatable {
    var hasFullAccess = false
    var phase = DictationSession.Phase.idle
    var canRecord = true
    var level: Float = 0
    var hasWaitingText = false
  }

  var onMicrophone: (() -> Void)?
  var onCancel: (() -> Void)?
  var onInsert: (() -> Void)?
  var onSpace: (() -> Void)?
  var onReturn: (() -> Void)?
  var onDelete: (() -> Void)?
  let nextKeyboard = KeyboardView.key(symbol: "globe", label: String(localized: "Next keyboard"))

  private let status = UILabel()
  private let microphone = UIButton(configuration: .filled())
  private let cancel = KeyboardView.key(
    symbol: "xmark", label: String(localized: "Cancel dictation"))
  private let insert = UIButton(configuration: .tinted())

  init() {
    super.init(frame: .zero)
    build()
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  func show(_ state: State) {
    let recording = state.phase.isRecording
    status.text = Self.message(for: state)
    cancel.alpha = recording || state.phase == .transcribing ? 1 : 0
    cancel.isUserInteractionEnabled = cancel.alpha == 1
    insert.isHidden = !state.hasWaitingText || recording

    var look = microphone.configuration ?? .filled()
    look.image = UIImage(systemName: recording ? "stop.fill" : "mic.fill")
    look.showsActivityIndicator = state.phase == .transcribing
    look.baseBackgroundColor = Palette.accent
    look.baseForegroundColor = Palette.onAccent
    microphone.configuration = look
    microphone.isEnabled =
      state.hasFullAccess && state.canRecord && state.phase != .transcribing
    microphone.accessibilityLabel =
      recording ? String(localized: "Finish dictation") : String(localized: "Start dictation")
    let swell = state.phase == .listening ? 1 + CGFloat(min(state.level, 1)) * 0.18 : 1
    microphone.transform = CGAffineTransform(scaleX: swell, y: swell)
  }

  private static func message(for state: State) -> String {
    guard state.hasFullAccess else {
      return String(localized: "Turn on Full Access in Settings to dictate")
    }
    guard state.canRecord else {
      return String(localized: "iOS is not letting this keyboard record")
    }
    switch state.phase {
    case .idle:
      return state.hasWaitingText
        ? String(localized: "Your words are ready") : String(localized: "Tap to speak")
    case .starting: return String(localized: "Starting")
    case .listening: return String(localized: "Listening")
    case .transcribing: return String(localized: "Writing")
    case .failed(let problem):
      switch problem {
      case .cannotRecord: return String(localized: "iOS is not letting this keyboard record")
      case .microphoneRefused:
        return String(localized: "Allow the microphone in the EnviousWispr app")
      case .microphoneSilent:
        return String(localized: "The microphone did not start. Tap to try again")
      case .nothingHeard: return String(localized: "Nothing heard. Tap to try again")
      case .languageNotReady:
        return String(localized: "Open the EnviousWispr app to download your language")
      case .languageNotSupported:
        return String(localized: "Dictation is not available in your language yet")
      case .transcriptionFailed:
        return String(localized: "That did not work. Tap to try again, your words are saved")
      }
    }
  }

  private func build() {
    status.font = .preferredFont(forTextStyle: .subheadline)
    status.adjustsFontForContentSizeCategory = true
    status.maximumContentSizeCategory = .accessibilityMedium
    status.textColor = Palette.secondaryText
    status.textAlignment = .center
    status.numberOfLines = 2
    status.accessibilityIdentifier = "status"

    var look = UIButton.Configuration.filled()
    look.cornerStyle = .capsule
    look.preferredSymbolConfigurationForImage = .init(pointSize: 28, weight: .semibold)
    microphone.configuration = look
    microphone.accessibilityIdentifier = "microphone"
    microphone.addAction(UIAction { [weak self] _ in self?.onMicrophone?() }, for: .touchUpInside)
    cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)

    insert.configuration?.title = String(localized: "Insert")
    insert.configuration?.cornerStyle = .capsule
    insert.tintColor = Palette.accent
    insert.addAction(UIAction { [weak self] _ in self?.onInsert?() }, for: .touchUpInside)

    let balance = UIView()
    let middle = UIStackView(arrangedSubviews: [cancel, microphone, balance])
    middle.alignment = .center
    middle.distribution = .equalSpacing

    let space = Self.key(title: String(localized: "space"), label: String(localized: "Space"))
    let enter = Self.key(symbol: "return", label: String(localized: "Return"))
    let delete = Self.key(symbol: "delete.left", label: String(localized: "Delete"))
    space.addAction(UIAction { [weak self] _ in self?.onSpace?() }, for: .touchUpInside)
    enter.addAction(UIAction { [weak self] _ in self?.onReturn?() }, for: .touchUpInside)
    delete.addAction(UIAction { [weak self] _ in self?.onDelete?() }, for: .touchUpInside)
    let bottom = UIStackView(arrangedSubviews: [nextKeyboard, space, delete, enter])
    bottom.spacing = 6

    let stack = UIStackView(arrangedSubviews: [status, insert, middle, bottom])
    stack.axis = .vertical
    stack.spacing = 10
    stack.setCustomSpacing(16, after: middle)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
      stack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      microphone.widthAnchor.constraint(equalToConstant: 84),
      microphone.heightAnchor.constraint(equalToConstant: 84),
      balance.widthAnchor.constraint(equalTo: cancel.widthAnchor),
      cancel.widthAnchor.constraint(equalToConstant: 48),
      nextKeyboard.widthAnchor.constraint(equalToConstant: 48),
      delete.widthAnchor.constraint(equalToConstant: 56),
      enter.widthAnchor.constraint(equalToConstant: 72),
      bottom.heightAnchor.constraint(equalToConstant: 46),
    ])
  }

  private static func key(title: String? = nil, symbol: String? = nil, label: String) -> UIButton {
    var look = UIButton.Configuration.filled()
    look.title = title
    look.image = symbol.flatMap { UIImage(systemName: $0) }
    look.baseBackgroundColor = Palette.surface
    look.baseForegroundColor = Palette.text
    look.background.cornerRadius = 10
    let button = UIButton(configuration: look)
    button.accessibilityLabel = label
    return button
  }
}
