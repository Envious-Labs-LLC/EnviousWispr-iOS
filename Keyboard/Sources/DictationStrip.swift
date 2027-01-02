import EnviousWisprDictation
import UIKit

/// What dictation says above the keys, in the suggestions' place, with a button to stop or
/// dismiss it and one for words that wait. It decides nothing.
final class DictationStrip: UIView {
  struct State: Equatable {
    var message: String
    /// Words that wait. The strip shows their beginning in quotes in place of `message`, which
    /// VoiceOver still says first.
    var waiting: String?
    /// What the cross does: end the dictation, or put the message away.
    var isBusy = false
    var offersInsert = false
    /// Takes the Insert button's place, after a word was learned.
    var offersUndo = false
    var language: LanguageSwitch?
    /// Nil while AI polish cannot be toggled for this recording; `true` when active, `false` when
    /// skipped for this take.
    var polish: Bool?
    /// False for what VoiceOver has been told already.
    var isSpoken = true
    /// The lips beside the message: only for this keyboard's own recording and its words.
    var lips: LipsView.Mood?
  }

  var onClose: (() -> Void)?
  var onInsert: (() -> Void)?
  var onLanguage: (() -> Void)?
  var onTogglePolish: (() -> Void)?
  var onUndo: (() -> Void)?
  /// What the lips move with while it listens.
  var level: @MainActor () -> Float {
    get { middle.lips.level }
    set { middle.lips.level = newValue }
  }

  private let middle = Middle()
  private var status: UILabel { middle.words }
  private let polishToggle = UIButton(configuration: .gray())
  private let language = UIButton(configuration: .gray())
  private let close = CloseButton(configuration: .plain())
  private let insert = UIButton(configuration: .filled())
  private var offersUndo = false
  /// What it says now, so that nothing is said twice.
  private var said: State?

  init() {
    super.init(frame: .zero)
    // As high as the suggestions it stands in for, so its text cannot grow, like the letters below.
    maximumContentSizeCategory = .large
    status.textColor = .label
    status.textAlignment = .center
    status.minimumScaleFactor = 0.8
    status.accessibilityIdentifier = "status"

    close.configuration?.image = UIImage(
      systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
    close.configuration?.baseForegroundColor = .label
    close.setContentCompressionResistancePriority(.required, for: .horizontal)
    close.setContentHuggingPriority(.required, for: .horizontal)
    close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)

    insert.configuration?.title = String(localized: "Insert")
    insert.configuration?.cornerStyle = .capsule
    insert.configuration?.buttonSize = .small
    insert.configuration?.baseBackgroundColor = Palette.accent
    insert.configuration?.baseForegroundColor = Palette.onAccent
    insert.setContentCompressionResistancePriority(.required, for: .horizontal)
    insert.setContentHuggingPriority(.required, for: .horizontal)
    insert.addAction(
      UIAction { [weak self] _ in
        if self?.offersUndo == true { self?.onUndo?() } else { self?.onInsert?() }
      }, for: .touchUpInside)

    polishToggle.configuration?.cornerStyle = .capsule
    polishToggle.configuration?.buttonSize = .small
    polishToggle.configuration?.background.backgroundInsets = NSDirectionalEdgeInsets(
      top: 6, leading: 0, bottom: 6, trailing: 0)
    polishToggle.setContentCompressionResistancePriority(.required, for: .horizontal)
    polishToggle.setContentHuggingPriority(.required, for: .horizontal)
    polishToggle.accessibilityIdentifier = "polishToggle"
    polishToggle.accessibilityLabel = String(localized: "AI polish")
    polishToggle.isHidden = true
    polishToggle.addAction(
      UIAction { [weak self] _ in self?.onTogglePolish?() }, for: .touchUpInside)

    language.configuration?.cornerStyle = .capsule
    language.configuration?.buttonSize = .small
    language.configuration?.baseForegroundColor = .label
    // Tappable over the whole height of the strip, and drawn smaller.
    language.configuration?.background.backgroundInsets = NSDirectionalEdgeInsets(
      top: 6, leading: 0, bottom: 6, trailing: 0)
    language.configuration?.titleLineBreakMode = .byTruncatingTail
    language.setContentCompressionResistancePriority(.required - 2, for: .horizontal)
    language.setContentHuggingPriority(.required, for: .horizontal)
    language.accessibilityIdentifier = "language"
    language.isHidden = true
    language.addAction(UIAction { [weak self] _ in self?.onLanguage?() }, for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [close, middle, polishToggle, language, insert])
    row.alignment = .center
    row.spacing = 4
    row.frame = bounds
    row.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(row)
    // The strip has no width until the keyboard is laid out.
    let middleMinWidth = middle.widthAnchor.constraint(greaterThanOrEqualToConstant: 104)
    middleMinWidth.priority = .required - 1
    middleMinWidth.isActive = true
    for requiredSize in [
      close.width,
      polishToggle.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
      language.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ] {
      requiredSize.priority = .required
      requiredSize.isActive = true
    }
    for size in [
      close.heightAnchor.constraint(equalTo: row.heightAnchor),
      middle.heightAnchor.constraint(equalTo: row.heightAnchor),
      polishToggle.heightAnchor.constraint(equalTo: row.heightAnchor),
      language.heightAnchor.constraint(equalTo: row.heightAnchor),
    ] {
      size.priority = .required - 1
      size.isActive = true
    }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  /// On an iPhone the keyboard begins a little above this row. A finger there means the button
  /// under it, as it does over the microphone key.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    super.hitTest(CGPoint(x: point.x, y: max(point.y, 0)), with: event)
  }

  /// Nil while the strip is away, so that a message which comes back is read again.
  func show(_ state: State?) {
    let reducingMotion = UIAccessibility.isReduceMotionEnabled
    middle.mood = state?.lips
    middle.lips.show(state?.lips ?? .still, reducingMotion: reducingMotion)
    guard let state else {
      said = nil
      polishToggle.isHidden = true
      middle.say(nil, or: nil)
      return
    }
    // The buttons first, so that the middle has its width when the words are fitted to it.
    insert.isHidden = !state.offersInsert && !state.offersUndo
    offersUndo = state.offersUndo
    let button = state.offersUndo ? String(localized: "Undo") : String(localized: "Insert")
    if insert.configuration?.title != button { insert.configuration?.title = button }
    polishToggle.isHidden = state.polish == nil
    if let isPolishOn = state.polish {
      let value = isPolishOn ? String(localized: "On") : String(localized: "Off")
      if polishToggle.accessibilityValue != value || polishToggle.configuration?.image == nil {
        polishToggle.configuration?.image =
          isPolishOn
          ? UIImage(
            systemName: "sparkles",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
          : Self.polishOffImage()
        polishToggle.configuration?.baseForegroundColor =
          isPolishOn ? Palette.accent : Palette.secondaryText
        polishToggle.configuration?.baseBackgroundColor = isPolishOn ? Palette.tint : nil
        polishToggle.accessibilityValue = value
        polishToggle.accessibilityHint =
          isPolishOn
          ? String(localized: "Tap to dictate without AI polish")
          : String(localized: "Tap to turn AI polish back on")
      }
    }
    language.isHidden = state.language == nil
    if said?.message != state.message || said?.waiting != state.waiting {
      said = state
      middle.say(state.message, or: state.waiting)
      // Reading the words says all of them, not only what there is room for.
      status.accessibilityLabel = state.waiting
      // Nobody using VoiceOver would otherwise know. Never while recording: it would be heard.
      if !state.isBusy, state.isSpoken {
        // Laid out first, so that the beginning it shows is the one said.
        layoutIfNeeded()
        UIAccessibility.announce(
          state.waiting == nil ? state.message : "\(state.message). \(status.text ?? "")")
      }
    }
    close.isCancel = state.isBusy
    close.accessibilityLabel =
      state.isBusy ? String(localized: "Cancel dictation") : String(localized: "Dismiss")
    // Set only when it changes, or the button would redraw itself every time.
    if let choice = state.language, language.configuration?.title != choice.title {
      language.configuration?.title = choice.title
      language.accessibilityLabel = choice.spokenName
    }
  }

  /// SF Symbols has no `sparkles.slash`, so render `sparkles` with a knocked-out diagonal slash
  /// matching native slashed symbols.
  private static func polishOffImage() -> UIImage? {
    let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    guard let sparkles = UIImage(systemName: "sparkles", withConfiguration: config) else {
      return nil
    }
    let size = sparkles.size
    let renderer = UIGraphicsImageRenderer(size: size)
    let rendered = renderer.image { context in
      sparkles.withTintColor(.black, renderingMode: .alwaysOriginal)
        .draw(in: CGRect(origin: .zero, size: size))
      let cg = context.cgContext
      let inset: CGFloat = 1.5
      let start = CGPoint(x: inset, y: inset)
      let end = CGPoint(x: size.width - inset, y: size.height - inset)
      cg.saveGState()
      cg.setBlendMode(.clear)
      cg.setLineWidth(3.6)
      cg.setLineCap(.round)
      cg.move(to: start)
      cg.addLine(to: end)
      cg.strokePath()
      cg.restoreGState()

      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setLineWidth(1.6)
      cg.setLineCap(.round)
      cg.move(to: start)
      cg.addLine(to: end)
      cg.strokePath()
    }
    return rendered.withRenderingMode(.alwaysTemplate)
  }
}

/// The cross. It is a round button like the microphone key across from it while it cancels a
/// dictation, and a bare cross while it only puts a message away.
private final class CloseButton: UIButton {
  var isCancel = false {
    didSet {
      guard isCancel != oldValue else { return }
      // As wide as the microphone key's cell while it cancels, so that both stand as far in.
      width.constant = isCancel ? 59 : 44
      setNeedsLayout()
    }
  }
  private(set) lazy var width = widthAnchor.constraint(equalToConstant: 44)

  private let disc = UIView()

  override func layoutSubviews() {
    super.layoutSubviews()
    if disc.superview == nil {
      disc.isUserInteractionEnabled = false
      // The letter keys' colours.
      disc.backgroundColor = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : .white
      }
      insertSubview(disc, at: 0)
    }
    disc.isHidden = !isCancel
    let size = min(bounds.width, bounds.height, 38)
    disc.bounds.size = CGSize(width: size, height: size)
    disc.center = CGPoint(x: bounds.midX, y: bounds.midY)
    disc.layer.cornerRadius = size / 2
  }
}

/// The lips and the message, side by side in the middle of what the buttons leave.
private final class Middle: UIView {
  let lips = LipsView()
  let words = UILabel()
  var mood: LipsView.Mood? { didSet { if mood != oldValue { setNeedsLayout() } } }

  /// Words that wait, shown from their beginning in one line.
  private var waiting: String?

  private static let plain = UIFont.systemFont(ofSize: 15, weight: .medium)
  private static let small = UIFont.systemFont(ofSize: 12, weight: .medium)
  private static let gap: CGFloat = 8
  /// More than one line of the widest iPhone holds.
  private static let mostShown = 80

  init() {
    super.init(frame: .zero)
    words.font = Self.plain
    addSubview(lips)
    addSubview(words)
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  func say(_ message: String?, or waiting: String?) {
    self.waiting = waiting
    words.numberOfLines = waiting == nil ? 2 : 1
    words.adjustsFontSizeToFitWidth = waiting == nil
    words.text = waiting.map { Self.beginning(of: $0, fitting: bounds.width - 4) } ?? message
    setNeedsLayout()
  }

  /// The words in quotes: all of them when one line of `width` holds them, and else their
  /// beginning, with the closing quote kept.
  private static func beginning(of waiting: String, fitting width: CGFloat) -> String {
    let line = waiting.prefix(mostShown).split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    func quoted(_ text: some StringProtocol) -> String {
      String(localized: "\u{201C}\(String(text))\u{201D}")
    }
    func fits(_ text: String) -> Bool {
      // Before the strip is laid out it has no width to fit.
      width <= 0 || (text as NSString).size(withAttributes: [.font: plain]).width <= width
    }
    let whole = quoted(line)
    if waiting.count <= mostShown, fits(whole) { return whole }
    var start = line[...]
    while !start.isEmpty, !fits(quoted(start + "\u{2026}")) { start = start.dropLast() }
    // Not in the middle of a word, unless that would leave out much.
    if line.dropFirst(start.count).first?.isWhitespace == false,
      let space = start.lastIndex(of: " "), start[space...].count <= 12
    {
      start = start[..<space]
    }
    while let last = start.last, " .,;:".contains(last) { start = start.dropLast() }
    return quoted(start + "\u{2026}")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if let waiting { words.text = Self.beginning(of: waiting, fitting: bounds.width - 4) }
    let text = (words.text ?? "") as NSString
    let oneLine = text.size(withAttributes: [.font: Self.plain]).width.rounded(.up)
    var lipsSize = CGSize.zero
    var font = Self.plain
    // With the row's own spacing, at least 8 pt stay between the words and what stands to their
    // right. Words that never have lips keep the whole middle, as before there were lips.
    let width = mood == nil ? bounds.width : bounds.width - 4
    // The same lips in every state, in their own proportions: as high as a full voice still
    // fits inside the strip.
    let lipsHeight = max(
      0,
      ((bounds.height - 1) * LipsShape.size.height / LipsShape.heightWithFullVoice).rounded(.down)
    )
    let shaped = CGSize(
      width: lipsHeight * LipsShape.size.width / LipsShape.size.height, height: lipsHeight)
    switch mood {
    case .listening, .writing:
      // They never leave: the words make room by getting smaller, then by wrapping.
      lipsSize = shaped
      if oneLine > width - Self.gap - lipsSize.width { font = Self.small }
    case .still where oneLine <= width - Self.gap - shaped.width:
      // Beside words that wait they give way first.
      lipsSize = shaped
    // The keyboard's lips are never calm: that is the first run's.
    case .still, .calm, .closed, nil:
      break
    }
    words.font = font
    lips.isHidden = lipsSize == .zero
    let taken = lips.isHidden ? 0 : lipsSize.width + Self.gap
    let room = max(width - taken, 0)
    let fitted = words.sizeThatFits(CGSize(width: room, height: bounds.height))
    let size = CGSize(
      width: min(fitted.width.rounded(.up), room),
      height: min(fitted.height.rounded(.up), bounds.height))
    // Centred between the buttons, until that would bring them too close on the right.
    let left = min((bounds.width - taken - size.width) / 2, width - taken - size.width)
    lips.frame = CGRect(
      x: left, y: (bounds.height - lipsSize.height) / 2, width: lipsSize.width,
      height: lipsSize.height)
    words.frame = CGRect(
      x: left + taken, y: (bounds.height - size.height) / 2, width: size.width,
      height: size.height)
  }
}

extension DictationStrip.State {
  /// Nothing to say while dictation rests: the suggestions show.
  init?(
    phase: DictationSession.Phase, waitingText: String?, polishProblem: PolishProblem?,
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
      self.init(message: message, isBusy: true)
      return
    default: break
    }
    switch phase {
    case .idle where waitingText != nil:
      self.init(
        message: limited(String(localized: "Your words are ready")),
        // After the limit, the sentence that says so takes the words' place.
        waiting: timeLimit == .reached ? nil : waitingText, offersInsert: true, lips: .still)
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
        isBusy: true, lips: .listening)
    case .transcribing:
      self.init(message: limited(String(localized: "Writing")), isBusy: true, lips: .writing)
    case .polishing:
      self.init(message: limited(String(localized: "Polishing")), isBusy: true, lips: .writing)
    case .failed(let problem):
      // Words that wait show once this is put away, so that Insert stands beside them.
      self.init(message: limited(Self.message(for: problem)))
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
