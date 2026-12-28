import UIKit

/// Which key a touch means, and what the keys show.
@MainActor
extension TypingEngine {
  /// How high the strip's bottom rim is under the suggestions.
  static let stripRim: CGFloat = 8

  /// Whether a finger going down at `point`, in the strip's bottom rim just above row 1 (8 pt
  /// under suggestions, 6 pt under the microphone key), belongs to the keys while you type (a key
  /// is down, or one went down or came up within `stripTouchGuard`).
  func takesStripTouch(at point: CGPoint) -> Bool {
    let strip = layout.stripFrame
    let bar = layout.stripBarFrame
    let inSuggestions = point.x >= strip.minX && point.x < strip.maxX
    let rimTop = inSuggestions ? strip.maxY - Self.stripRim : bar.maxY - 6
    guard point.y < layout.touchAreaFrame.minY, point.y >= rimTop,
      point.x >= bar.minX, point.x < bar.maxX
    else { return false }
    if !touches.isEmpty { return true }
    guard let last = lastKeyTouchAt else { return false }
    let elapsed = clock() - last
    return elapsed >= 0 && elapsed < Self.stripTouchGuard
  }

  /// `point`, or for one above the keys (a strip touch `takesStripTouch(at:)` gave them) the same
  /// spot on row 1's top edge.
  func pointOnKeys(_ point: CGPoint) -> CGPoint {
    let top = layout.touchAreaFrame.minY
    return point.y < top ? CGPoint(x: point.x, y: top) : point
  }

  /// The kind of key a finger going down at `point` lands on, or nil off the keys: what
  /// `touchBegan(id:at:)` will press, up to the next-letter odds choosing a neighbouring letter.
  /// Cheap and free of side effects, so the key's haptic can fire before any typing.
  func keyKind(at point: CGPoint) -> KeyKind? {
    layout.hitTest(pointOnKeys(point))?.kind
  }

  /// The kinds of every key a finger holds down now, its slide's key too.
  var pressedKinds: Set<KeyKind> {
    Set(touches.values.flatMap { [$0.key.kind] + ($0.slideKey.map { [$0.kind] } ?? []) })
  }

  /// A key's label as it reads now: upper case on the letters page with shift on.
  func displayLabel(for key: KeyboardKey) -> String {
    guard let character = key.character else { return key.label }
    return isUppercase ? character.uppercased() : character
  }

  /// The key a touch going down at `point` presses: the one under it, or a neighbouring letter
  /// within `letterReach` points that is enough likelier to come next in the word. Delete and shift
  /// give way only in the middle of a word typed fast: an L tapped low is no delete ("usually").
  func key(at point: CGPoint) -> KeyboardKey? {
    let point = pointOnKeys(point)
    guard let key = layout.hitTest(point) else { return nil }
    let isBesideLetters = key.kind == .delete || key.kind == .shift
    guard key.character != nil || isBesideLetters && isTypingWordFast, let model = letterOdds,
      layerState.layer == .letters,
      field.takesWords, target.autocorrectionType != .no, shift.state != .locked
    else { return key }
    let near = layout.keys.filter {
      $0.character != nil && $0.kind != key.kind
        && Self.distance(from: point, to: $0.hitFrame) < letterReach
    }
    guard !near.isEmpty, let continuations = continuationMass(model, computeIfMissing: true) else {
      return key
    }
    // An accented letter without a key of its own is typed from its base letter's (é from e).
    var mass = [Double](repeating: 0, count: continuations.count)
    let keyed = Set(
      layout.keys.compactMap { key in
        key.character.flatMap { $0.count == 1 ? model.codes[Character($0)] : nil }
      })
    for (code, share) in continuations.enumerated() where share > 0 {
      mass[keyed.contains(UInt8(code)) ? code : Int(model.baseCodes[code])] += share
    }
    let total = mass.reduce(0, +)
    func odds(_ key: KeyboardKey) -> Double? {
      guard let text = key.character, text.count == 1, let code = model.codes[Character(text)]
      else { return nil }
      return log(mass[Int(code)] + total * 1e-4)
    }
    guard let own = isBesideLetters ? log(total * Self.deleteOrShiftShare) : odds(key) else {
      return key
    }
    var best = (key: key, score: own)
    for other in near {
      guard let theirs = odds(other) else { continue }
      let distance = Double(Self.distance(from: point, to: other.hitFrame))
      let score = theirs - letterOddsPerPoint * distance
      if score > best.score { best = (other, score) }
    }
    return best.key
  }

  /// Whether the last key was a letter of the word being typed, tapped a moment ago. Anyone who
  /// stops to correct a slip takes longer, and a delete ends it.
  private var isTypingWordFast: Bool {
    guard let letterTypedAt, isMidTappedWord else { return false }
    return clock() - letterTypedAt < Self.fastTypingPause
  }

  /// The word list's next-letter frequencies after the word being typed, or nil when they can't
  /// help: inside something that isn't a word, or a word the list doesn't have.
  func continuationMass(_ model: TypingDecoderModel, computeIfMissing: Bool = false) -> [Double]? {
    guard model === letterOdds else { return nil }
    let before = typingContext ?? ""
    let token = AutocorrectEngine.wordAtCursor(in: before)
    if token == nil, let last = before.last, last.isLetter || last.isNumber || last == "'" {
      return nil
    }
    guard let prefix = model.encode((token ?? "").lowercased()) else { return nil }
    if prefix.isEmpty {
      if let cached = wordStartMass { return cached }
      guard computeIfMissing else { return nil }
      let mass = model.continuations(after: [])
      wordStartMass = .some(mass)
      return mass
    }
    if let cache = continuationCache, cache.prefix == prefix { return cache.mass }
    guard computeIfMissing else { return nil }
    let mass = model.continuations(after: prefix)
    continuationCache = (prefix, mass)
    return mass
  }

  /// Whether a shift press goes down while another finger holds an uncommitted space or delete:
  /// caps lock stays on through that quick rollover, as Apple's does.
  func capsLockHoldsThroughRollover(for key: KeyboardKey) -> Bool {
    key.kind == .shift && shift.state == .locked
      && touches.values.contains {
        !$0.committed && ($0.key.kind == .space || $0.key.kind == .delete)
      }
  }

  /// A thumb that landed low on the letters' last row and slides mostly down onto the space bar:
  /// the touch moved to space, or nil for any other move.
  func rowTwoSlideToSpace(_ touch: ActiveTouch, at point: CGPoint) -> ActiveTouch? {
    guard touch.key.character != nil, !touch.committed, touch.key.row == 2,
      touch.downPoint.y >= touch.key.frame.midY,
      let space = layout.hitTest(point), space.kind == .space
    else { return nil }
    let dx = point.x - touch.downPoint.x
    let dy = point.y - touch.downPoint.y
    guard dy >= (isMidTappedWord ? 14 : 8), dy > abs(dx) else { return nil }
    var moved = touch
    moved.claimed = false
    moved.key = space
    moved.startPoint = point
    return moved
  }

  /// The character key under `point` that a 123 or shift press types on letting go, or nil over
  /// any other key or off the keys.
  func slideTarget(for touch: ActiveTouch, at point: CGPoint) -> KeyboardKey? {
    guard Self.slidesToType(touch), let under = layout.hitTest(point), under.character != nil,
      under.kind != touch.key.kind
    else { return nil }
    return under
  }

  /// Whether a word is being tapped (not just after a swiped word or a held space).
  var isMidTappedWord: Bool {
    guard swipedWord == nil, !spacePending else { return false }
    if !tokenTaps.isEmpty { return true }
    guard let last = typingContext?.last else { return false }
    return last.isLetter || last == "'"
  }

  /// Types a touch that began as a swipe and turned out to be a tap.
  func commitRescuedSwipeTap(id: Int, at point: CGPoint) {
    touchBegan(id: id, at: point)
    touchEnded(id: id, at: point)
  }

  /// Marks a held 123 or #+= as a two-thumb chord, so lifting it returns to `returnLayer`.
  func noteTypedDuringHeldLayerSwitch() {
    for (id, var held) in touches where held.returnLayer != nil && !held.typedWhileHeld {
      held.typedWhileHeld = true
      touches[id] = held
    }
  }

  /// A 123 or #+= touch lifted: slid onto a character, it types that character and goes back;
  /// used in a two-thumb chord or slid back to the page key, it goes back; off the keys it types
  /// nothing.
  func layerSwitchEnded(_ touch: ActiveTouch, at point: CGPoint) {
    guard let returnLayer = touch.returnLayer else { return }
    if !touch.typedWhileHeld, let character = slideTarget(for: touch, at: point)?.character {
      if dropsSuggestionSpace(before: character) || !correctWord(endingWith: character) {
        insert(character)
      }
      layerState.switchTo(returnLayer)
      rebuildLayout()
      refreshAutoCapitalization()
      return
    }
    let slidBack = touch.hasSlid && layout.hitTest(point)?.kind == .layerSwitch(returnLayer)
    guard touch.typedWhileHeld || slidBack else { return }
    if touch.typedWhileHeld { commitHeldRolloverTouches() }
    layerState.switchTo(returnLayer)
    if returnLayer == .letters, shift.state != .locked { shift.reset() }
    rebuildLayout()
    if returnLayer == .letters { refreshAutoCapitalization() }
  }
}
