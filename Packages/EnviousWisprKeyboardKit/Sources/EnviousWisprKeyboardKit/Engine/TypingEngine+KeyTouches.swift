import UIKit

/// What a finger on the keys does, from touch-down to letting go.
@MainActor
extension TypingEngine {
  func touchBegan(id: Int, at point: CGPoint) {
    // A second finger while the space bar moves the cursor types nothing.
    if isTrackpadActive { return }
    let downPoint = point
    let point = pointOnKeys(point)
    guard let rawKey = layout.hitTest(point) else { return }
    lastKeyTouchAt = clock()
    // Read before the rollover below commits a held space: a second finger's shift press must
    // not unlock caps lock.
    let capsLockHolds = capsLockHoldsThroughRollover(for: rawKey)
    // Rollover: what another finger holds goes in before `key(at:)` weighs the next letter, so
    // the odds are those after it.
    commitHeldRolloverTouches()
    guard let key = key(at: point) else { return }

    var touch = ActiveTouch(
      key: key, downKey: key, startPoint: point, downPoint: downPoint, point: point,
      committed: false)
    touch.claimed = !key.takes(point)
    switch key.kind {
    case .character, .delete, .space, .returnKey: noteTypedDuringHeldLayerSwitch()
    default: break
    }
    switch key.kind {
    case .shift:
      letterTypedAt = nil
      if !capsLockHolds {
        let isVoiceOver = id == KeyboardKeyPlaneView.voiceOverTouch
        shift.shiftDown(
          now: clock(),
          within: isVoiceOver
            ? ShiftStateMachine.voiceOverWindow : ShiftStateMachine.doubleTapWindow)
      }
    case .delete:
      deleteBackward()
    case .layerSwitch(let next):
      touch.returnLayer = layerState.layer
      layerState.switchTo(next)
      if next == .letters, shift.state != .locked { shift.reset() }
      rebuildLayout()
      if next == .letters { refreshAutoCapitalization() }
    case .character, .space, .returnKey, .microphone, .globe, .emoji:
      break
    }
    touches[id] = touch
    touchOrder.append(id)
    onChange?()
  }

  /// `time` is the touch's own (`UITouch.timestamp`), else now.
  func touchMoved(id: Int, to point: CGPoint, time: TimeInterval? = nil) {
    guard var touch = touches[id] else { return }
    touch.point = point

    // The accent callout: a drag selects the cell under the finger.
    if activeAccentTouchID == id, var menu = activeAccentMenu {
      let index = accentIndex(in: menu, at: point)
      touches[id] = touch
      if index != menu.selectedIndex {
        menu.selectedIndex = index
        activeAccentMenu = menu
        onSelectionStep?()
        onChange?()
      }
      return
    }

    // The space bar, once held, moves the cursor.
    if touch.key.kind == .space, touch.isTrackpad {
      moveTrackpad(&touch, id: id, to: point, time: time ?? clock())
      touches[id] = touch
      return
    }

    // Holding 123, #+= or shift and sliding: the character key under the finger shows its pop-up;
    // over any other key, or off the keys, none does. Swipes start on letters only.
    if Self.slidesToType(touch) {
      let next = slideTarget(for: touch, at: point)
      let changed = next?.kind != touch.slideKey?.kind
      if changed {
        touch.slideKey = next
        if next != nil { touch.hasSlid = true }
      }
      touches[id] = touch
      if changed { onChange?() }
      return
    }

    // A thumb that lands low on row 3 and slides onto the space bar means the space.
    if let space = rowTwoSlideToSpace(touch, at: point) {
      touches[id] = space
      onChange?()
      return
    }

    // Sliding across character keys changes the key. A letter the next-letter odds claimed keeps
    // the touch while it stays within reach, and every other touch keeps its key through a few
    // points of drift across the border so a thumb's roll doesn't type the neighbour.
    let cushion = touch.claimed ? letterReach : Self.characterBorderCushion
    if !isFastRoll(touch, at: time), touch.key.character != nil, !touch.committed,
      let under = layout.hitTest(point), under.character != nil, under.kind != touch.key.kind,
      Self.distance(from: point, to: touch.key.hitFrame) >= cushion
    {
      touch.claimed = false
      touch.key = under
      touch.startPoint = point
      touches[id] = touch
      onChange?()
      return
    }
    touches[id] = touch
  }

  /// A letter's touch still so young in the middle of a word that its move is a rolling thumb.
  private func isFastRoll(_ touch: ActiveTouch, at time: TimeInterval?) -> Bool {
    guard isLetterGestureContext, isMidTappedWord, touch.key.character?.first?.isLetter == true,
      let downTime = touch.downTime, let time
    else { return false }
    let elapsed = time - downTime
    return elapsed > 0 && elapsed < 0.14
  }

  func touchEnded(id: Int, at point: CGPoint) {
    guard var touch = touches.removeValue(forKey: id) else { return }
    touchOrder.removeAll { $0 == id }
    lastKeyTouchAt = clock()
    touch.point = point

    if activeAccentTouchID == id, let menu = activeAccentMenu {
      let chosen = menu.options[accentIndex(in: menu, at: point)]
      closeAccentMenu()
      // Let go well below the held key, the callout closes with nothing typed, as Apple's does
      // (iOS 27.2: 55 pt down types, 60 pt cancels; any distance up types).
      if point.y - menu.keyFrame.midY <= Self.accentCancelDrop, !touch.committed {
        commitAccentSelection(chosen)
      }
      onChange?()
      return
    }

    // What acts on the lift asks this first.
    let swipedAway = isSwipedAway(touch)
    switch touch.key.kind {
    case .character:
      if !touch.committed, !swipedAway { commitCharacter(touch.key, at: touch.startPoint) }
    case .shift:
      // Hold shift, slide to a letter, let go: a capital.
      if let under = slideTarget(for: touch, at: point) { commitCharacter(under, at: point) }
      shift.shiftUp()
    case .space:
      if touch.isTrackpad {
        liftTrackpad(&touch)
      } else if !touch.committed, !swipedAway {
        typeSpace(at: unsplit(touch.startPoint))
      }
    case .returnKey:
      if !swipedAway { typeReturn() }
    case .layerSwitch:
      layerSwitchEnded(touch, at: point)
    case .emoji:
      if !swipedAway { onEmojiKey?() }
    case .delete, .microphone, .globe:
      break
    }
    onChange?()
  }

  /// A finger that went down on the bottom row and lifts two key heights or more above there was
  /// not pressing a key. On an iPhone with a home button that is Control Center's swipe from the
  /// screen's bottom edge, which iOS ends here as an ordinary lift, so a key that acts on the lift
  /// must tell it from a tap. The row is the one the finger went down on: on its way up it slides
  /// onto other keys. A shorter flick still counts, as on Apple's keyboard.
  private func isSwipedAway(_ touch: ActiveTouch) -> Bool {
    touch.downKey.row == 3
      && touch.downPoint.y - touch.point.y >= 2 * touch.downKey.frame.height
  }

  func touchCancelled(id: Int) {
    if activeAccentTouchID == id { closeAccentMenu() }
    guard touches.removeValue(forKey: id) != nil else { return }
    touchOrder.removeAll { $0 == id }
    onChange?()
  }

  /// Drops every finger, when the keyboard goes away or the field changes under them.
  func cancelAllTouches() {
    let hadTouches = !touches.isEmpty || activeAccentMenu != nil || isSwiping
    touches.removeAll()
    touchOrder.removeAll()
    isSwiping = false
    swipePreview = nil
    closeAccentMenu()
    if shift.isHeld { shift.shiftUp() }
    if hadTouches { onChange?() }
  }

  /// Types the character, space or accent each finger still holds, because another key went down.
  func commitHeldRolloverTouches() {
    for id in touchOrder {
      guard var touch = touches[id], !touch.committed else { continue }
      if touch.key.kind == .space {
        typeSpace(at: unsplit(touch.startPoint))
      } else if touch.key.character == nil {
        continue
      } else if activeAccentTouchID == id, let menu = activeAccentMenu {
        commitAccentSelection(menu.selectedOption)
        closeAccentMenu()
      } else {
        commitCharacter(touch.key, at: touch.startPoint)
      }
      touch.committed = true
      touches[id] = touch
    }
  }

  /// A place on the keys as on the unsplit keyboard, where autocorrect reads taps.
  func unsplit(_ point: CGPoint) -> CGPoint {
    CGPoint(x: layout.unsplitX(point.x), y: point.y)
  }
}

// MARK: - Accents

extension TypingEngine {
  /// Opens the held key's accents, if the finger stayed still and the key has any.
  @discardableResult
  func openAccentMenuIfEligible(forTouch id: Int) -> Bool {
    guard activeAccentMenu == nil, let touch = touches[id], !touch.committed,
      let base = touch.key.character,
      hypot(touch.point.x - touch.startPoint.x, touch.point.y - touch.startPoint.y)
        <= Self.accentSlop,
      let options = AccentCatalog.options(for: base, uppercase: isUppercase), options.count > 1
    else { return false }
    let menu =
      if let arrangement = AccentCatalog.arrangement(for: base, uppercase: isUppercase) {
        AccentMenu.build(
          for: touch.key.frame, arrangement: arrangement, in: layout.width,
          horizontalInset: layout.horizontalInset)
      } else {
        AccentMenu.build(
          for: touch.key.frame, rawOptions: options, in: layout.width,
          horizontalInset: layout.horizontalInset)
      }
    activeAccentMenu = menu
    activeAccentTouchID = id
    accentOpenCell = menu.index(for: touch.point)
    onChange?()
    return true
  }

  /// The callout's selection for a finger at `point` (`accentOpenCell`).
  private func accentIndex(in menu: AccentMenu, at point: CGPoint) -> Int {
    let under = menu.index(for: point)
    guard let open = accentOpenCell else { return under }
    if under == open { return menu.selectedIndex }
    accentOpenCell = nil
    return under
  }

  private func closeAccentMenu() {
    activeAccentMenu = nil
    activeAccentTouchID = nil
    accentOpenCell = nil
  }
}
