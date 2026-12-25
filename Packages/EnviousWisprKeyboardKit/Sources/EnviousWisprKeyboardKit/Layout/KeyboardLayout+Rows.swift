import CoreGraphics

/// The joined keyboard's four rows.
extension KeyboardLayout {
  static let bottomSwitchWidthRatio: CGFloat = 1.56
  static let returnWidthRatio: CGFloat = 2.40
  static let compactReturnWidthRatio: CGFloat = 2.18

  static func characterRows(for layer: KeyboardLayer) -> [[String]] {
    let punctuation = [".", ",", "?", "!", "'"]
    switch layer {
    case .letters:
      return EnglishKeys.letterRows
    case .numbers:
      return [
        "1234567890".map(String.init),
        ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
        punctuation,
      ]
    case .symbols:
      return [
        ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
        ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
        punctuation,
      ]
    }
  }

  /// A keycap before its touch target is known.
  struct Keycap {
    let kind: KeyKind
    let row: Int
    var frame: CGRect
    let label: String
    var isRightHalf = false
  }

  static func label(for kind: KeyKind) -> String {
    switch kind {
    case .character(let text): text
    case .shift: "shift"
    case .layerSwitch(.letters): "ABC"
    case .layerSwitch(.numbers): "123"
    case .layerSwitch(.symbols): "#+="
    case .delete: "delete"
    case .space: "space"
    case .returnKey: "return"
    case .microphone: "microphone"
    case .globe: "globe"
    case .emoji: "emoji"
    }
  }

  static func pageSwitch(from layer: KeyboardLayer) -> KeyKind {
    .layerSwitch(layer == .letters ? .numbers : .letters)
  }

  /// Row 3's leading key: shift, or the switch between 123 and #+=.
  static func rowThreeLead(on layer: KeyboardLayer) -> KeyKind {
    switch layer {
    case .letters: .shift
    case .numbers: .layerSwitch(.symbols)
    case .symbols: .layerSwitch(.numbers)
    }
  }

  static func rowKeys(_ page: Page) -> [KeyboardKey] {
    tiled(topRows(page) + bottomRow(page), page: page)
  }

  private static func cap(
    _ kind: KeyKind, row: Int, x: CGFloat, width: CGFloat, page: Page
  ) -> Keycap {
    Keycap(
      kind: kind, row: row,
      frame: CGRect(x: x, y: page.rowY(row), width: width, height: page.metrics.keyHeight),
      label: label(for: kind))
  }

  private static func topRows(_ page: Page) -> [Keycap] {
    let m = page.metrics
    let rows = characterRows(for: page.layer)
    let letter = letterWidth(innerWidth: page.innerWidth, metrics: m)
    let modifier = modifierWidth(letterWidth: letter, metrics: m)
    var caps: [Keycap] = []

    func addCharacters(_ characters: [String], row: Int, startX: CGFloat, width: CGFloat) {
      for (index, character) in characters.enumerated() {
        let x = startX + CGFloat(index) * (width + m.gap)
        caps.append(cap(.character(character), row: row, x: x, width: width, page: page))
      }
    }
    func centredStart(_ count: Int) -> CGFloat {
      page.inset + (page.innerWidth - CGFloat(count) * (letter + m.gap) + m.gap) / 2
    }

    for row in 0..<2 {
      addCharacters(rows[row], row: row, startX: centredStart(rows[row].count), width: letter)
    }
    let lead = rowThreeLead(on: page.layer)
    caps.append(cap(lead, row: 2, x: page.left, width: modifier, page: page))
    if page.layer == .letters {
      addCharacters(rows[2], row: 2, startX: centredStart(rows[2].count), width: letter)
    } else {
      // Apple's punctuation row: five wide keys on the s to k columns, between the modifiers.
      let edgeGap = 1.5 * (letter + m.gap) - modifier
      let count = CGFloat(rows[2].count)
      let room = page.innerWidth - 2 * (m.side + modifier + edgeGap) - (count - 1) * m.gap
      addCharacters(
        rows[2], row: 2, startX: page.left + modifier + edgeGap, width: room / count)
    }
    caps.append(cap(.delete, row: 2, x: page.right - modifier, width: modifier, page: page))
    return caps
  }

  // MARK: - Row 4

  private static func bottomRow(_ page: Page) -> [Keycap] {
    if page.field.hasTextRows, let column = page.metrics.bottomRowReturnColumn {
      return columnBottomRow(page, returnColumn: column)
    }
    let onColumns =
      page.field.hasTextRows
      || page.field == .webSearch && page.metrics.bottomRowReturnColumn == nil
    // Apple's portrait row stands on row 3's letter columns wherever its keys are tall.
    if onColumns, page.metrics.keyHeight >= 40 { return portraitBottomRow(page) }
    return addressBottomRow(page)
  }

  /// Turned, and on the Duo folded: the page key, the globe and emoji on row 1's columns, space
  /// up to return's column.
  private static func columnBottomRow(_ page: Page, returnColumn: CGFloat) -> [Keycap] {
    let m = page.metrics
    let letter = letterWidth(innerWidth: page.innerWidth, metrics: m)
    let pitch = letter + m.gap
    let returnX = page.left + returnColumn * pitch
    let leadColumns = m.bottomRowLeadColumn ?? 1
    var caps: [Keycap] = []
    for (index, kind) in leadingKeys(page).enumerated() {
      let column = index == 0 ? 0 : leadColumns + CGFloat(index - 1)
      let width = index == 0 ? leadColumns * pitch - m.gap : letter
      caps.append(
        cap(kind, row: 3, x: page.left + column * pitch, width: width, page: page))
    }
    let spaceX = page.left + (leadColumns + CGFloat(caps.count - 1)) * pitch
    let spaceWidth = max(letter, returnX - m.gap - spaceX)
    caps.append(cap(.space, row: 3, x: spaceX, width: spaceWidth, page: page))
    caps.append(
      cap(.returnKey, row: 3, x: returnX, width: page.right - returnX, page: page))
    return caps
  }

  /// Upright: 123 and emoji (or the globe on a Home-button iPhone) share the width from the edge
  /// to z's right edge, the space bar runs from x to n, and return from m to the edge. In a web
  /// search field Apple's return is 1.75 keys' pitch wide with a `.` one pitch wide before it
  /// (iPhone 17 Pro, iOS 26.5 and 27.2).
  private static func portraitBottomRow(_ page: Page) -> [Keycap] {
    let m = page.metrics
    let letter = letterWidth(innerWidth: page.innerWidth, metrics: m)
    let pitch = letter + m.gap
    let returnX = page.left + (page.field == .webSearch ? 8.25 : 7.5) * pitch
    var block = leadingKeys(page)
    // Beside the globe, the emoji key takes x's column, where Apple's dictation key is.
    let emojiHasColumn = page.showsGlobe && page.showsEmoji
    if emojiHasColumn { block.removeLast() }

    var caps: [Keycap] = []
    var x = page.left
    let blockWidth = (2.5 * pitch - CGFloat(block.count) * m.gap) / CGFloat(block.count)
    for kind in block {
      caps.append(cap(kind, row: 3, x: x, width: blockWidth, page: page))
      x += blockWidth + m.gap
    }
    if emojiHasColumn {
      caps.append(cap(.emoji, row: 3, x: x, width: letter, page: page))
      x += pitch
    }
    var spaceEnd = returnX - m.gap
    if page.field == .webSearch {
      spaceEnd -= pitch
      caps.append(
        cap(.character("."), row: 3, x: spaceEnd + m.gap, width: letter, page: page))
    }
    caps.append(
      cap(.space, row: 3, x: x, width: max(letter, spaceEnd - x), page: page))
    caps.append(
      cap(.returnKey, row: 3, x: returnX, width: page.right - returnX, page: page))
    return caps
  }

  /// URL and email fields, and web search turned: function keys as wide as shift, the space bar
  /// taking what the field's extra keys leave.
  private static func addressBottomRow(_ page: Page) -> [Keycap] {
    let m = page.metrics
    let letter = letterWidth(innerWidth: page.innerWidth, metrics: m)
    let modifier = modifierWidth(letterWidth: letter, metrics: m)
    let isCompact = page.showsGlobe || page.showsEmoji || !page.field.hasTextRows
    let switchWidth = isCompact ? modifier : letter * bottomSwitchWidthRatio
    let returnWidth =
      isCompact ? letter * compactReturnWidthRatio : letter * returnWidthRatio + m.gap
    let leading = leadingKeys(page).enumerated().map {
      ($0.element, $0.offset == 0 ? switchWidth : modifier)
    }
    var trailing = page.field.keysRightOfSpace.map { (KeyKind.character($0), letter) }
    trailing.append((.returnKey, returnWidth))
    let fixed = (leading + trailing).reduce(0) { $0 + $1.1 + m.gap }
    let row =
      leading + [(.space, max(letter, page.right - page.left - fixed))] + trailing
    var caps: [Keycap] = []
    var x = page.left
    for (kind, width) in row {
      caps.append(cap(kind, row: 3, x: x, width: width, page: page))
      x += width + m.gap
    }
    return caps
  }

  static func leadingKeys(_ page: Page) -> [KeyKind] {
    var keys = [pageSwitch(from: page.layer)]
    if page.showsGlobe { keys.append(.globe) }
    if page.showsEmoji { keys.append(.emoji) }
    return keys
  }

  // MARK: - Touch targets

  /// Splits every gap down the middle; outer keys reach the edges.
  private static func tiled(_ caps: [Keycap], page: Page) -> [KeyboardKey] {
    let m = page.metrics
    // Apple's emoji key takes taps only well inside its keycap, 6 pt in from each side and
    // 7.5 pt below its top, and the margins around it type nothing: a finger aimed at 123 or
    // space that lands near it doesn't switch keyboards. Not on the Duo unfolded upright.
    let emojiTakesTheMiddle = m.keyHeight >= 40 && page.posture != .unfoldedWide
    let space = caps.first { $0.kind == .space }?.frame
    var spaceBand: ClosedRange<CGFloat>?
    var keys: [KeyboardKey] = []
    for row in 0..<4 {
      let items = caps.filter { $0.row == row }.sorted { $0.frame.minX < $1.frame.minX }
      let (top, bottom) = page.hitRows(row)
      for (index, item) in items.enumerated() {
        let minX = index == 0 ? 0 : (items[index - 1].frame.maxX + item.frame.minX) / 2
        let maxX =
          index == items.count - 1
          ? page.width : (item.frame.maxX + items[index + 1].frame.minX) / 2
        var hit = CGRect(x: minX, y: top, width: maxX - minX, height: bottom - top)
        if item.kind == .space, index > 0, items[index - 1].kind == .emoji {
          // Apple leaves a 9 pt strip between its emoji key and the space bar that types
          // nothing. Space takes half of it, keeping a dead buffer beside emoji.
          let emojiEnd = items[index - 1].frame.maxX - (emojiTakesTheMiddle ? 6 : 0)
          if hit.minX - emojiEnd > 4.5 {
            hit.origin.x -= 4.5
            hit.size.width += 4.5
          }
        }
        if row == 2, let space, item.frame.midX > space.minX, item.frame.midX < space.maxX {
          // The gap above the space bar is the space bar's, as Apple's is (iOS 27.2): row 3's
          // keys over it end at their keycaps. Elsewhere gaps split, so a low m over return
          // stays m.
          hit.size.height = item.frame.maxY - top
          let band = spaceBand ?? minX...maxX
          spaceBand = min(band.lowerBound, minX)...max(band.upperBound, maxX)
        }
        if item.kind == .emoji, emojiTakesTheMiddle {
          hit = CGRect(
            x: item.frame.minX + 6, y: item.frame.minY + 7.5,
            width: item.frame.width - 12, height: bottom - item.frame.minY - 7.5)
        }
        var key = KeyboardKey(
          kind: item.kind, row: row, frame: item.frame, hitFrame: hit, label: item.label)
        if item.kind == .space, let spaceBand {
          key.gapHitFrame = CGRect(
            x: spaceBand.lowerBound, y: page.rowY(3) - m.rowGap,
            width: spaceBand.upperBound - spaceBand.lowerBound, height: m.rowGap / 2)
        }
        keys.append(key)
      }
    }
    return keys
  }

  // MARK: - The microphone key

  /// At the strip's trailing end, centred on the words' line. Its target covers the strip from
  /// top to bottom, less a dead buffer beside the last suggestion.
  static func microphoneKey(_ page: Page) -> KeyboardKey {
    let m = page.metrics
    let height = min(KeyboardMetrics.microphoneKeyHeight, m.stripPillHeight)
    let width =
      m.appleBar ? KeyboardMetrics.microphoneKeyWidth : KeyboardMetrics.duoMicrophoneKeyWidth
    let end = page.width - page.inset
    let x =
      m.appleBar ? end - (KeyboardMetrics.microphoneCellWidth + width) / 2 : page.right - width
    let frame = CGRect(x: x, y: m.stripTextCenter - height / 2, width: width, height: height)
    let hitX =
      m.appleBar
      ? end - KeyboardMetrics.microphoneCellWidth + KeyboardMetrics.microphoneDeadBuffer
      : frame.minX - max(0, m.gap - KeyboardMetrics.microphoneDeadBuffer)
    let hit = CGRect(x: hitX, y: 0, width: end - hitX, height: m.stripArea - m.rowOneReach)
    return KeyboardKey(
      kind: .microphone, row: -1, frame: frame, hitFrame: hit, label: label(for: .microphone))
  }
}
