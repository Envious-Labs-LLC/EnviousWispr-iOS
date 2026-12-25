import EnviousWisprDictation
import UIKit

final class KeyboardViewController: UIInputViewController {
  private let board = KeyboardView()
  private var microphone: WebMicrophone?
  private var session: DictationSession?
  /// The field a recording began in. Text never goes into a different one by itself.
  private var origin: UUID?
  private var waitingText: String?
  private var isVisible = false

  override func viewDidLoad() {
    super.viewDidLoad()
    // Ours is the microphone key here; without this iOS adds Apple's beside it.
    hasDictationKey = true
    board.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(board)
    NSLayoutConstraint.activate([
      board.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      board.topAnchor.constraint(equalTo: view.topAnchor),
      board.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    board.onMicrophone = { [weak self] in self?.microphoneTapped() }
    board.onCancel = { [weak self] in self?.session?.cancel() }
    board.onInsert = { [weak self] in self?.insertWaitingText() }
    board.onSpace = { [weak self] in self?.textDocumentProxy.insertText(" ") }
    board.onReturn = { [weak self] in self?.textDocumentProxy.insertText("\n") }
    board.onDelete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
    board.nextKeyboard.addTarget(
      self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    NotificationCenter.default.addObserver(
      self, selector: #selector(leaving), name: .NSExtensionHostWillResignActive, object: nil)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    isVisible = true
    KeyboardStatus().recordFullAccess(hasFullAccess)
    if hasFullAccess, session == nil { prepareToRecord() }
    setNeedsUpdateProperties()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    isVisible = false
    leaving()
  }

  override func updateProperties() {
    super.updateProperties()
    board.nextKeyboard.isHidden = !needsInputModeSwitchKey
    board.show(
      KeyboardView.State(
        hasFullAccess: hasFullAccess, phase: session?.phase ?? .idle,
        canRecord: session?.canRecord != false, level: session?.level ?? 0,
        hasWaitingText: waitingText != nil))
  }

  private func prepareToRecord() {
    let microphone = WebMicrophone(host: view)
    #if targetEnvironment(simulator)
      let speech = SimulatorSpeech()
    #else
      let speech = AppleSpeech()
    #endif
    let session = DictationSession(microphone: microphone, speech: speech)
    session.onText = { [weak self] in self?.deliver($0) }
    self.microphone = microphone
    self.session = session
  }

  private func microphoneTapped() {
    guard let session else { return }
    if session.isRecording {
      session.finish()
    } else if session.unfinishedAudio != nil {
      session.retry()
    } else {
      origin = textDocumentProxy.documentIdentifier
      session.start(locale: .current)
    }
  }

  /// Leaving mid-sentence keeps the words: they wait behind Insert.
  @objc private func leaving() {
    session?.finish()
  }

  private func deliver(_ text: String) {
    if isVisible, textDocumentProxy.documentIdentifier == origin {
      insert(text)
    } else {
      waitingText = (waitingText ?? "") + InsertionSpacing.text(text, after: waitingText)
      setNeedsUpdateProperties()
    }
  }

  private func insertWaitingText() {
    guard let text = waitingText else { return }
    waitingText = nil
    insert(text)
    setNeedsUpdateProperties()
  }

  private func insert(_ text: String) {
    let before = textDocumentProxy.documentContextBeforeInput
    textDocumentProxy.insertText(InsertionSpacing.text(text, after: before))
  }
}
