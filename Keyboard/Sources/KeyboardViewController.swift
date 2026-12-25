import EnviousWisprDictation
import UIKit

final class KeyboardViewController: UIInputViewController {
  private let board = KeyboardView()
  private let dictation = KeyboardDictation.shared

  override func viewDidLoad() {
    super.viewDidLoad()
    board.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(board)
    NSLayoutConstraint.activate([
      board.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      board.topAnchor.constraint(equalTo: view.topAnchor),
      board.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    board.onMicrophone = { [weak self] in
      guard let self else { return }
      dictation.microphoneTapped(in: self)
    }
    board.onCancel = { [weak self] in self?.dictation.cancel() }
    board.onInsert = { [weak self] in
      guard let self, let text = dictation.takeWaitingText() else { return }
      insert(text)
    }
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
    // Asks iOS to leave out its own microphone key. It ignores this when set earlier, and
    // sometimes here too.
    hasDictationKey = true
    dictation.appeared(in: self)
    setNeedsUpdateProperties()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    leaving()
  }

  override func updateProperties() {
    super.updateProperties()
    let session = dictation.session
    board.nextKeyboard.isHidden = !needsInputModeSwitchKey
    board.show(
      KeyboardView.State(
        hasFullAccess: hasFullAccess, phase: session?.phase ?? .idle,
        canRecord: session?.canRecord != false, level: session?.level ?? 0,
        hasWaitingText: dictation.waitingText != nil))
  }

  func insert(_ text: String) {
    let before = textDocumentProxy.documentContextBeforeInput
    textDocumentProxy.insertText(InsertionSpacing.text(text, after: before))
  }

  @objc private func leaving() { dictation.left(self) }
}
