import UIKit

/// The row above the keys: three suggestions as Apple's prediction bar sets them, or the host's own
/// view in their place.
@MainActor
final class SuggestionStripView: UIView {
  var onSelect: ((KeyboardSuggestion) -> Void)?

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
          guard let suggestion = button?.suggestion else { return }
          self?.onSelect?(suggestion)
        }, for: .touchUpInside)
      addSubview(button)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  func show(_ suggestions: [KeyboardSuggestion]) {
    guard suggestions != self.suggestions else { return }
    self.suggestions = suggestions
    refresh()
  }

  /// Which slot shows each suggestion: in order, except a lone emoji, swiped word or prediction,
  /// which takes the centre. A revert keeps the left slot.
  static func slots(for suggestions: [KeyboardSuggestion]) -> [Int] {
    if suggestions.count == 1, ![.keepLiteral, .secondary, .revert].contains(suggestions[0].kind) {
      return [1]
    }
    return Array(suggestions.indices.prefix(3))
  }

  private var shown: [KeyboardSuggestion] { hostContent == nil ? suggestions : [] }

  private func refresh() {
    let slots = Self.slots(for: shown)
    for (index, button) in slotButtons.enumerated() {
      button.palette = palette
      button.suggestion = slots.firstIndex(of: index).map { shown[$0] }
    }
    for divider in dividers { divider.backgroundColor = palette.stripDivider }
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hostContent?.frame = hostFrame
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
    let slots = Self.slots(for: shown)
    let filled = Set(slots)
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

/// One slot: a word, an emoji, or a word to put back with its arrow.
@MainActor
private final class SuggestionButton: UIControl {
  var suggestion: KeyboardSuggestion? { didSet { if suggestion != oldValue { refresh() } } }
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
    let isRevert = suggestion?.kind == .revert
    let showsPill = suggestion.map { $0.isBubbled || isHighlighted } ?? false
    let ink = showsPill ? palette.stripPillText : palette.stripText
    isUserInteractionEnabled = suggestion != nil
    isAccessibilityElement = suggestion != nil
    accessibilityLabel = suggestion?.displayText
    accessibilityHint = isRevert ? String(localized: "Undoes the autocorrection") : nil
    label.text = suggestion?.displayText
    label.textColor = ink
    arrow.isHidden = !isRevert
    arrow.tintColor = ink
    pill.isHidden = !showsPill
    pill.backgroundColor = palette.stripPillFill
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let suggestion, bounds.width > 0 else { return }
    let arrowSize = arrow.intrinsicContentSize
    let arrowRoom = arrow.isHidden ? 0 : arrowSize.width + Self.arrowGap
    let room = max(20, bounds.width - 12 - arrowRoom)
    label.font = suggestion.kind == .emoji ? Self.emojiFont : Self.wordFont
    var size = label.intrinsicContentSize
    if suggestion.kind != .emoji, size.width > room {
      label.font = Self.smallFont
      size = label.intrinsicContentSize
    }
    let width = min(room, ceil(size.width))
    let left = (bounds.width - arrowRoom - width) / 2
    label.frame = CGRect(
      x: left, y: textCenter - size.height / 2, width: width, height: size.height)
    arrow.frame = CGRect(
      x: left + width + Self.arrowGap, y: textCenter - arrowSize.height / 2,
      width: arrowSize.width, height: arrowSize.height)
    let pillWidth =
      fillsCell ? bounds.width : min(bounds.width, width + arrowRoom + 2 * Self.pillPadding)
    pill.frame = CGRect(
      x: (bounds.width - pillWidth) / 2, y: textCenter - pillHeight / 2,
      width: pillWidth, height: pillHeight)
    pill.layer.cornerRadius = pillHeight / 2
  }
}
