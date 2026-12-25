import CoreGraphics

/// Where a split keyboard's halves end. Apple's split keyboard on the Duo unfolded upright
/// (iOS 27.2 simulator, 801 pt keyboard) has 46.3 pt keycaps on a 57 pt pitch, shift and delete
/// 63.3 pt, 123 66.7 pt, globe and emoji 40.7 pt, return 66 pt. Each half starts at the
/// keyboard's side and the middle, about 220 pt, holds no key.
struct SplitGeometry: Equatable, Sendable {
  static let keyWidth: CGFloat = 46.3
  static let gap: CGFloat = 10.7
  static let pitch = keyWidth + gap
  static let modifierWidth: CGFloat = 63.3
  static let layerSwitchWidth: CGFloat = 66.7
  static let smallKeyWidth: CGFloat = 40.7
  static let returnWidth: CGFloat = 66
  /// How far left of the right half's first key the strip starts (Apple's first prediction).
  static let stripLead: CGFloat = 38.3

  /// The left half's right edge (row 1's last keycap) and the right half's left edge.
  let leftEdge: CGFloat
  let rightEdge: CGFloat

  /// Touches right of this belong to the right half.
  var middle: CGFloat { (leftEdge + rightEdge) / 2 }
  /// How far the right half would move left to sit one gap after the left half.
  var shift: CGFloat { rightEdge - leftEdge - Self.gap }

  /// One row's keys for each half: an even row splits down the middle, an odd one gives its
  /// middle key to both halves, as Apple's English split keeps G and V on both sides.
  static func halves(_ row: [String]) -> (left: [String], right: [String]) {
    let half = row.count / 2
    return (Array(row.prefix(row.count - half)), Array(row.suffix(row.count - half)))
  }
}

/// The split keyboard: each half laid out and tiled with its own touch targets.
extension KeyboardLayout {
  static func splitKeys(_ page: Page) -> (keys: [KeyboardKey], split: SplitGeometry) {
    typealias Split = SplitGeometry
    let rows = characterRows(for: page.layer)
    var caps: [Keycap] = []

    func add(_ kind: KeyKind, row: Int, x: CGFloat, width: CGFloat, right: Bool) {
      let frame = CGRect(
        x: x, y: page.rowY(row), width: width, height: page.metrics.keyHeight)
      caps.append(
        Keycap(kind: kind, row: row, frame: frame, label: label(for: kind), isRightHalf: right))
    }
    /// Lays one row's halves `indent` in from each side; returns their inner edges.
    @discardableResult
    func addRow(_ row: Int, indent: CGFloat) -> SplitGeometry {
      let (left, right) = Split.halves(rows[row])
      let leftX = page.left + indent
      let rightX = page.right - indent - CGFloat(right.count) * Split.pitch + Split.gap
      for (start, characters) in [(leftX, left), (rightX, right)] {
        for (index, character) in characters.enumerated() {
          add(
            .character(character), row: row, x: start + CGFloat(index) * Split.pitch,
            width: Split.keyWidth, right: start == rightX)
        }
      }
      return SplitGeometry(
        leftEdge: leftX + CGFloat(left.count) * Split.pitch - Split.gap, rightEdge: rightX)
    }

    let split = addRow(0, indent: 0)
    addRow(1, indent: Split.pitch / 2)
    addRow(2, indent: 1.5 * Split.pitch)
    add(
      rowThreeLead(on: page.layer), row: 2, x: page.left, width: Split.modifierWidth, right: false)
    add(
      .delete, row: 2, x: page.right - Split.modifierWidth, width: Split.modifierWidth, right: true)

    // Row 4: the page switch, globe, emoji and a space bar on the left; a space bar, the
    // field's extra keys and return on the right.
    var x = page.left
    for (index, kind) in leadingKeys(page).enumerated() {
      let width = index == 0 ? Split.layerSwitchWidth : Split.smallKeyWidth
      add(kind, row: 3, x: x, width: width, right: false)
      x += width + Split.gap
    }
    add(.space, row: 3, x: x, width: max(Split.keyWidth, split.leftEdge - x), right: false)

    var trailing = page.field.keysRightOfSpace.map { (KeyKind.character($0), Split.smallKeyWidth) }
    trailing.append((.returnKey, Split.returnWidth))
    let trailingWidth = trailing.reduce(0) { $0 + $1.1 + Split.gap }
    let spaceWidth = max(Split.keyWidth, page.right - split.rightEdge - trailingWidth)
    add(.space, row: 3, x: split.rightEdge, width: spaceWidth, right: true)
    x = split.rightEdge + spaceWidth + Split.gap
    for (kind, width) in trailing {
      add(kind, row: 3, x: x, width: width, right: true)
      x += width + Split.gap
    }
    return (tiledHalves(caps, page: page), split)
  }

  /// Each half tiles from its side to half a gap past its inner key; the middle is no key's.
  private static func tiledHalves(_ caps: [Keycap], page: Page) -> [KeyboardKey] {
    let edge = SplitGeometry.gap / 2
    var keys: [KeyboardKey] = []
    for row in 0..<4 {
      let (top, bottom) = page.hitRows(row)
      for right in [false, true] {
        let items = caps.filter { $0.row == row && $0.isRightHalf == right }
          .sorted { $0.frame.minX < $1.frame.minX }
        for (index, item) in items.enumerated() {
          let minX =
            index == 0
            ? (right ? item.frame.minX - edge : 0)
            : (items[index - 1].frame.maxX + item.frame.minX) / 2
          let maxX =
            index == items.count - 1
            ? (right ? page.width : item.frame.maxX + edge)
            : (item.frame.maxX + items[index + 1].frame.minX) / 2
          let hit = CGRect(x: minX, y: top, width: maxX - minX, height: bottom - top)
          keys.append(
            KeyboardKey(
              kind: item.kind, row: row, frame: item.frame, hitFrame: hit, label: item.label))
        }
      }
    }
    return keys
  }
}
