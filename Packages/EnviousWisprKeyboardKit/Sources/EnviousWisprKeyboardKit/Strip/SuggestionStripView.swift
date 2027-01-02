import UIKit

/// Undo for the last dictation, in the strip's first slot.
public enum UndoChip: Equatable, Sendable {
  case hidden
  case offered
  /// Taking the words back has gone on long enough to show it.
  case working
}

/// The row above the keys: three suggestions as Apple's prediction bar sets them, or the host's own
/// view in their place.
@MainActor
final class SuggestionStripView: UIView {
  var onSelect: ((KeyboardSuggestion) -> Void)?
  var onUndo: (() -> Void)?
  var onInsertLastDictation: (() -> Void)?

  var undoChip = UndoChip.hidden { didSet { if undoChip != oldValue { refresh() } } }
  var offersLastDictation = false { didSet { if offersLastDictation != oldValue { refresh() } } }

  var palette = KeyboardPalette(isDark: false) {
    didSet { if palette != oldValue { refresh() } }
  }
  /// The host's view, over the suggestions while it is set.
  var hostContent: UIView? {
    didSet {
      guard hostContent !== oldValue else { return }
      if oldValue?.superview === self { oldValue?.removeFromSuperview() }
      if let hostContent {
        hostContent.frame = hostFrame
        addSubview(hostContent)
      }
      refresh()
    }
  }
  private(set) var suggestions: [KeyboardSuggestion] = []

  /// The slots, in this view's coordinates, and the sizes around them.
  struct Geometry: Equatable {
    var slots: [CGRect] = []
    var textCenter: CGFloat = 0
    var pillHeight: CGFloat = 0
    /// Apple's bar: a pending word's bubble fills its cell, and a divider stands before the
    /// microphone key.
    var isAppleBar = true
  }
  var geometry = Geometry() { didSet { if geometry != oldValue { setNeedsLayout() } } }

  private let slotButtons = (0..<3).map { _ in SuggestionButton() }
  private let lastDictationButton = LastDictationPillButton()
  /// Between the slots, then beside the microphone key.
  private let dividers = (0..<3).map { _ in UIView() }

  override init(frame: CGRect) {
    super.init(frame: frame)
    for divider in dividers {
      divider.isUserInteractionEnabled = false
      addSubview(divider)
    }
    for button in slotButtons {
      button.addAction(
        UIAction { [weak self, weak button] _ in
          if button?.undo == .offered { self?.onUndo?() }
          guard let suggestion = button?.suggestion else { return }
          self?.onSelect?(suggestion)
        }, for: .touchUpInside)
      addSubview(button)
    }
    lastDictationButton.addAction(
      UIAction { [weak self] _ in self?.onInsertLastDictation?() }, for: .touchUpInside)
    addSubview(lastDictationButton)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  func show(_ suggestions: [KeyboardSuggestion]) {
    guard suggestions != self.suggestions else { return }
    self.suggestions = suggestions
    refresh()
  }

  /// Which slot shows each suggestion: in order, except a lone emoji, swiped word or prediction,
  /// which takes the centre. A revert keeps the left slot. Undo takes the left slot from them all,
  /// and the first two suggestions take the others.
  static func slots(for suggestions: [KeyboardSuggestion], besideUndo: Bool = false) -> [Int] {
    if suggestions.count == 1, ![.keepLiteral, .secondary, .revert].contains(suggestions[0].kind) {
      return [1]
    }
    if besideUndo { return suggestions.indices.prefix(2).map { $0 + 1 } }
    return Array(suggestions.indices.prefix(3))
  }

  private var shown: [KeyboardSuggestion] { hostContent == nil ? suggestions : [] }
  private var showsUndo: Bool { undoChip != .hidden && hostContent == nil }
  private var showsLastDictation: Bool {
    hostContent == nil && shown.isEmpty && !showsUndo && offersLastDictation
  }
  private var slots: [Int] { Self.slots(for: shown, besideUndo: showsUndo) }

  private func refresh() {
    let slots = slots
    for (index, button) in slotButtons.enumerated() {
      button.palette = palette
      button.undo = index == 0 && showsUndo ? undoChip : .hidden
      button.suggestion = slots.firstIndex(of: index).map { shown[$0] }
    }
    lastDictationButton.palette = palette
    lastDictationButton.isShown = showsLastDictation
    for divider in dividers { divider.backgroundColor = palette.stripDivider }
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hostContent?.frame = hostFrame
    lastDictationButton.textCenter = geometry.textCenter
    lastDictationButton.pillHeight = geometry.pillHeight
    let maxPillWidth = max(44, bounds.width - 16)
    let pillButtonWidth = min(
      bounds.width, lastDictationButton.preferredWidth(maxWidth: maxPillWidth))
    lastDictationButton.frame = CGRect(
      x: (bounds.width - pillButtonWidth) / 2, y: 0, width: pillButtonWidth, height: bounds.height)
    guard geometry.slots.count == slotButtons.count else { return }
    for (button, slot) in zip(slotButtons, geometry.slots) {
      button.frame = slot
      button.textCenter = geometry.textCenter
      button.pillHeight = geometry.pillHeight
      button.fillsCell = geometry.isAppleBar
    }
    for (divider, edge) in zip(dividers, dividerEdges) {
      divider.isHidden = edge == nil
      guard let edge else { continue }
      let height = min(24, geometry.pillHeight, bounds.height - 2)
      divider.frame = CGRect(
        x: edge - 1, y: geometry.textCenter - height / 2, width: 1, height: height)
    }
  }

  /// As much of the strip as is centred on the words' line, where the microphone key is too.
  private var hostFrame: CGRect {
    let reach = min(geometry.textCenter, bounds.height - geometry.textCenter)
    guard reach > 0 else { return bounds }
    return CGRect(
      x: 0, y: geometry.textCenter - reach, width: bounds.width, height: 2 * reach)
  }

  /// Where each divider stands: only between two filled slots, and never beside a bubble in Apple's
  /// bar or after a revert.
  private var dividerEdges: [CGFloat?] {
    let slots = slots
    let filled = Set(slots).union(showsUndo ? [0] : [])
    let bubbled = Set(zip(shown, slots).filter { $0.0.isBubbled }.map(\.1))
    let isReverting = shown.first?.kind == .revert
    func isPlain(_ index: Int) -> Bool {
      filled.contains(index) && !(geometry.isAppleBar && bubbled.contains(index))
    }
    return (0..<3).map { index in
      if index == 2 {
        return geometry.isAppleBar && isPlain(2) ? geometry.slots[2].maxX : nil
      }
      guard isPlain(index), isPlain(index + 1), !(isReverting && index == 0) else { return nil }
      return geometry.slots[index].maxX
    }
  }
}

extension KeyboardSuggestion {
  /// Drawn in a bubble: what space will put in, or what a tap puts back.
  fileprivate var isBubbled: Bool { willAutoReplace || kind == .revert }
}

/// One slot: a word, an emoji, a word to put back with its arrow, or Undo for a dictation.
@MainActor
private final class SuggestionButton: UIControl {
  var suggestion: KeyboardSuggestion? { didSet { if suggestion != oldValue { refresh() } } }
  var undo = UndoChip.hidden { didSet { if undo != oldValue { refresh() } } }
  var palette = KeyboardPalette(isDark: false) { didSet { if palette != oldValue { refresh() } } }
  var textCenter: CGFloat = 0 { didSet { if textCenter != oldValue { setNeedsLayout() } } }
  var pillHeight: CGFloat = 0 { didSet { if pillHeight != oldValue { setNeedsLayout() } } }
  var fillsCell = true { didSet { if fillsCell != oldValue { setNeedsLayout() } } }

  private static let pillPadding: CGFloat = 12
  private static let arrowGap: CGFloat = 5
  private static let wordFont = UIFont.systemFont(ofSize: 17)
  private static let smallFont = UIFont.systemFont(ofSize: 15)
  private static let emojiFont = UIFont.systemFont(ofSize: 22)

  private let pill = UIView()
  private let label = UILabel()
  private let arrow = UIImageView(
    image: UIImage(
      systemName: "arrow.uturn.backward",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)))

  override init(frame: CGRect) {
    super.init(frame: frame)
    pill.isUserInteractionEnabled = false
    label.lineBreakMode = .byTruncatingTail
    label.textAlignment = .center
    accessibilityTraits = .button
    addSubview(pill)
    addSubview(label)
    addSubview(arrow)
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { refresh() } } }

  private func refresh() {
    let isUndo = undo != .hidden
    let isRevert = suggestion?.kind == .revert
    let isFilled = suggestion != nil || isUndo
    let showsPill = (suggestion?.isBubbled ?? false) || (isFilled && isHighlighted)
    // Pressed, Undo is written as the words are: the accent is hard to read on the fill.
    let ink = showsPill ? palette.stripPillText : isUndo ? palette.accent : palette.stripText
    isUserInteractionEnabled = isFilled
    isAccessibilityElement = isFilled
    accessibilityLabel =
      isUndo ? String(localized: "Undo dictation", bundle: .module) : suggestion?.displayText
    accessibilityHint =
      isRevert ? String(localized: "Undoes the autocorrection", bundle: .module) : nil
    label.text = isUndo ? String(localized: "Undo", bundle: .module) : suggestion?.displayText
    label.textColor = ink
    arrow.isHidden = !(isRevert || isUndo)
    arrow.tintColor = ink
    alpha = undo == .working ? 0.4 : 1
    pill.isHidden = !showsPill
    pill.backgroundColor = palette.stripPillFill
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard suggestion != nil || undo != .hidden, bounds.width > 0 else { return }
    let isEmoji = suggestion?.kind == .emoji
    let arrowSize = arrow.intrinsicContentSize
    let arrowRoom = arrow.isHidden ? 0 : arrowSize.width + Self.arrowGap
    let room = max(20, bounds.width - 12 - arrowRoom)
    label.font = isEmoji ? Self.emojiFont : Self.wordFont
    var size = label.intrinsicContentSize
    if !isEmoji, size.width > room {
      label.font = Self.smallFont
      size = label.intrinsicContentSize
    }
    let width = min(room, ceil(size.width))
    let left = (bounds.width - arrowRoom - width) / 2
    // Undo's arrow stands before its word, a revert's after.
    let arrowFirst = undo != .hidden
    label.frame = CGRect(
      x: arrowFirst ? left + arrowRoom : left, y: textCenter - size.height / 2,
      width: width, height: size.height)
    arrow.frame = CGRect(
      x: arrowFirst ? left : left + width + Self.arrowGap, y: textCenter - arrowSize.height / 2,
      width: arrowSize.width, height: arrowSize.height)
    let pillWidth =
      fillsCell ? bounds.width : min(bounds.width, width + arrowRoom + 2 * Self.pillPadding)
    pill.frame = CGRect(
      x: (bounds.width - pillWidth) / 2, y: textCenter - pillHeight / 2,
      width: pillWidth, height: pillHeight)
    pill.layer.cornerRadius = pillHeight / 2
  }
}

/// Compact idle-strip pill to re-insert the most recent completed dictation.
@MainActor
private final class LastDictationPillButton: UIControl {
  var isShown = false { didSet { if isShown != oldValue { refresh() } } }
  var palette = KeyboardPalette(isDark: false) { didSet { if palette != oldValue { refresh() } } }
  var textCenter: CGFloat = 0 { didSet { if textCenter != oldValue { setNeedsLayout() } } }
  var pillHeight: CGFloat = 0 { didSet { if pillHeight != oldValue { setNeedsLayout() } } }

  private static let horizontalPadding: CGFloat = 12
  private static let iconGap: CGFloat = 6
  private static let labelFont = UIFont.systemFont(ofSize: 15, weight: .medium)

  private let pill = UIView()
  private let icon = UIImageView(
    image: UIImage(
      systemName: "arrow.uturn.left",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)))
  private let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    pill.isUserInteractionEnabled = false
    icon.isUserInteractionEnabled = false
    label.font = Self.labelFont
    label.text = String(localized: "Insert last", bundle: .module)
    label.lineBreakMode = .byTruncatingTail
    label.textAlignment = .center
    accessibilityTraits = .button
    addSubview(pill)
    addSubview(icon)
    addSubview(label)
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { refresh() } } }

  func preferredWidth(maxWidth: CGFloat) -> CGFloat {
    let iconSize = icon.intrinsicContentSize
    let labelSize = label.intrinsicContentSize
    let content = iconSize.width + Self.iconGap + ceil(labelSize.width)
    return min(maxWidth, max(44, content + 2 * Self.horizontalPadding))
  }

  private func refresh() {
    isHidden = !isShown
    isUserInteractionEnabled = isShown
    isAccessibilityElement = isShown
    accessibilityLabel = isShown ? String(localized: "Insert last dictation", bundle: .module) : nil
    pill.backgroundColor = isHighlighted ? palette.stripPillFill : palette.chipFill
    label.textColor = palette.stripPillText
    icon.tintColor = isHighlighted ? palette.stripPillText : palette.accent
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard isShown, bounds.width > 0, bounds.height > 0 else { return }
    let centerY = textCenter > 0 ? textCenter : bounds.midY
    let visualHeight =
      pillHeight > 0 ? min(32, pillHeight, bounds.height) : min(32, bounds.height)
    let pillWidth = min(bounds.width, preferredWidth(maxWidth: bounds.width))
    pill.frame = CGRect(
      x: (bounds.width - pillWidth) / 2, y: centerY - visualHeight / 2,
      width: pillWidth, height: visualHeight)
    pill.layer.cornerRadius = visualHeight / 2

    let iconSize = icon.intrinsicContentSize
    let labelSize = label.intrinsicContentSize
    let innerWidth = max(20, pillWidth - 2 * Self.horizontalPadding)
    let labelRoom = max(10, innerWidth - iconSize.width - Self.iconGap)
    let labelWidth = min(labelRoom, ceil(labelSize.width))
    let contentWidth = iconSize.width + Self.iconGap + labelWidth
    let startX = (bounds.width - contentWidth) / 2
    icon.frame = CGRect(
      x: startX, y: centerY - iconSize.height / 2, width: iconSize.width, height: iconSize.height)
    label.frame = CGRect(
      x: startX + iconSize.width + Self.iconGap, y: centerY - labelSize.height / 2,
      width: labelWidth, height: labelSize.height)
  }
}
