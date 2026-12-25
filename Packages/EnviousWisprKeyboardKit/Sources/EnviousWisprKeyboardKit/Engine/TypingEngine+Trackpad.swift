import UIKit

/// The space bar's trackpad, as Apple's moves it (`TrackpadCursor`): held, it moves the cursor
/// through the text in two dimensions, faster the faster the finger.
@MainActor
extension TypingEngine {
  /// Whether the space bar is moving the cursor now.
  var isTrackpadActive: Bool {
    touches.values.contains(where: \.isTrackpad)
  }

  /// The space bar held `trackpadHoldDelay` without sliding: the trackpad starts where the finger
  /// is, so letting go types no space. Only the hold starts it: Apple's types a space for a quick
  /// tap that drifts (iOS 27.2: taps of 60 to 150 ms sliding 8 to 24 pt, slides of 40 pt in
  /// 150 ms).
  func holdSpace(forTouch id: Int) {
    guard var touch = touches[id], touch.key.kind == .space, !touch.committed, !touch.isTrackpad,
      hypot(touch.point.x - touch.startPoint.x, touch.point.y - touch.startPoint.y)
        <= Self.trackpadActivationDistance
    else { return }
    let now = clock()
    touch.isTrackpad = true
    touch.trackpadPath = [TrackpadCursor.Sample(time: now, point: touch.point)]
    touch.trackpad = TrackpadCursor.State(
      before: target.documentContextBeforeInput,
      after: target.documentContextAfterInput,
      hasText: target.hasText,
      wrapWidth: TrackpadCursor.wrapWidth(forWidth: width),
      lineHeight: Self.trackpadFont().lineHeight,
      width: Self.trackpadWidth
    )
    touches[id] = touch
    // A space or swiped word just typed is no longer the last thing typed.
    forgetTypingContext()
    lastSpaceAt = nil
    swipedWord = nil
    onTrackpadHaptic?(TrackpadHapticEvent(kind: .latch, timestamp: now))
    onChange?()
  }

  /// The trackpad's finger moved to `point`.
  func moveTrackpad(_ touch: inout ActiveTouch, id: Int, to point: CGPoint, time: TimeInterval) {
    let offset = trackpadStep(&touch, to: point, time: time)
    touches[id] = touch
    moveCursor(by: offset)
  }

  /// The UTF-16 offset to move the cursor by for a finger now at `point`. The finger's speed sets
  /// how far the cursor's point goes (`TrackpadCursor.gain(speed:)`); with no time between moves
  /// (a test's clock) it goes as far as the finger.
  private func trackpadStep(
    _ touch: inout ActiveTouch, to point: CGPoint, time: TimeInterval
  ) -> Int {
    let sample = TrackpadCursor.Sample(time: time, point: point)
    let last = touch.trackpadPath.last ?? sample
    touch.trackpadPath = time > last.time ? touch.trackpadPath.suffix(7) + [sample] : [sample]
    guard var state = touch.trackpad else { return 0 }
    var offset = 0
    if state.nearsEdge, catchUp(&state) { offset = state.settle(at: time) }
    let gain = TrackpadCursor.gain(speed: TrackpadCursor.speed(along: touch.trackpadPath))
    let dx = point.x - last.point.x
    let dy = point.y - last.point.y
    let vertical =
      touch.trackpadPath.count > 1
      ? TrackpadCursor.isVertical(touch.trackpadPath) : abs(dy) > abs(dx)
    offset += state.move(by: CGVector(dx: dx * gain, dy: dy * gain), at: time, vertical: vertical)
    if state.nearsEdge, catchUp(&state) { offset += state.settle(at: time) }
    let events = state.drainHapticEvents()
    touch.trackpad = state
    if !events.isEmpty {
      for event in events { onTrackpadHaptic?(event) }
    } else if dx != 0 || dy != 0 {
      onTrackpadMovement?(time)
    }
    return offset
  }

  /// Adds what the field shows beyond the trackpad's copy of the text, if it does.
  private func catchUp(_ state: inout TrackpadCursor.State) -> Bool {
    state.catchUp(
      before: target.documentContextBeforeInput, after: target.documentContextAfterInput,
      width: Self.trackpadWidth)
  }

  /// The field changed: while the trackpad is on that's mostly the host following its moves. It
  /// may show more of the text, or that the cursor is at the text's start or a line's end, so the
  /// cursor goes where the point is once more.
  func trackpadFieldChanged() {
    guard let (id, found) = touches.first(where: { $0.value.isTrackpad }),
      var state = found.trackpad
    else { return }
    if state.nearsEdge { _ = catchUp(&state) }
    let offset = state.settle(at: clock())
    touches[id]?.trackpad = state
    moveCursor(by: offset)
  }

  /// The trackpad finger lifts: the cursor goes where the point is, among the rows known.
  func liftTrackpad(_ touch: inout ActiveTouch) {
    guard var state = touch.trackpad else { return }
    let offset = state.settle(at: clock(), lifting: true)
    touch.trackpad = state
    moveCursor(by: offset)
  }

  /// Moves the cursor `offset` UTF-16 units: what the keys knew of the text by the old cursor no
  /// longer holds.
  private func moveCursor(by offset: Int) {
    guard offset != 0 else { return }
    forgetTypingContext()
    tokenTaps.removeAll()
    finishedWord = nil
    retroactiveRepair.cursorMoved()
    suggestionSpaceBefore = nil
    target.adjustTextPosition(byCharacterOffset: offset)
    refreshAutoCapitalization()
    refreshSuggestions()
  }

  private static var trackpadWidths: (font: UIFont, widths: [Character: CGFloat]) = (
    .systemFont(ofSize: 17), [:]
  )

  /// Body text, as most fields show it (17 pt, larger with Dynamic Type): the font the trackpad
  /// measures characters in (`trackpadWidth`).
  static func trackpadFont() -> UIFont {
    let font = UIFont.preferredFont(forTextStyle: .body)
    if font != trackpadWidths.font { trackpadWidths = (font, [:]) }
    return font
  }

  /// A character's width in `trackpadFont()`, measured once.
  static func trackpadWidth(_ character: Character) -> CGFloat {
    if let width = trackpadWidths.widths[character] { return width }
    let width =
      character.isNewline
      ? 0
      : (String(character) as NSString).size(withAttributes: [.font: trackpadWidths.font]).width
    trackpadWidths.widths[character] = width
    return width
  }
}
