import CoreGraphics
import Foundation

/// The number pad, for `.numberPad`, `.asciiCapableNumberPad` and `.decimalPad` fields (iOS
/// brings its own keyboard for phone pads and secure fields). It follows Apple's pad (iOS 26.5
/// and 27.2 simulators, iPhone 17 Pro and SE): three columns of digits with letters under 2 to
/// 9, 6 pt apart, and turned, 137.33 pt keycaps centred with the letters right of the digit.
/// The decimal pad puts the region's separator in the blank corner. Delete and the separator
/// have no keycap, and a pressed digit greys with no pop-up. Apple's pad has no bar above it;
/// ours keeps the strip and sits in the letter keys' band, so the keyboard keeps its height
/// from a text field to a number field.
enum KeyboardNumberPad {
  /// What Apple prints under each digit.
  static func letters(for digit: String) -> String? {
    switch digit {
    case "2": "ABC"
    case "3": "DEF"
    case "4": "GHI"
    case "5": "JKL"
    case "6": "MNO"
    case "7": "PQRS"
    case "8": "TUV"
    case "9": "WXYZ"
    default: nil
    }
  }

  static func decimalSeparator(_ locale: Locale = .current) -> String {
    locale.decimalSeparator ?? "."
  }

  /// The separator the decimal pad draws; tests set it.
  nonisolated(unsafe) static var separator = decimalSeparator()

  static let gap: CGFloat = 6
  static let landscapeKeyWidth: CGFloat = 412.0 / 3
  /// On the Duo unfolded and upright Apple's pad is its split keyboard's right half: 101.33 pt
  /// keycaps, 7 pt apart, ending 80 pt from the screen's right edge (iOS 27.2). Folded, its
  /// keycaps are 7 pt apart too, on its letter keys' edges.
  static let splitKeyWidth: CGFloat = 304.0 / 3
  static let splitRightMargin: CGFloat = 80
  static let duoGap: CGFloat = 7
}

extension KeyboardLayout {
  static func numberPadKeys(_ page: Page, isSplit: Bool) -> [KeyboardKey] {
    let m = page.metrics
    let gap = page.posture == .phone ? KeyboardNumberPad.gap : KeyboardNumberPad.duoGap
    let columns = numberPadColumns(page, isSplit: isSplit, gap: gap)
    let keyHeight = (m.totalHeight - m.keysBottom - m.stripArea - 3 * gap) / 4
    let corner: KeyKind? =
      page.field == .decimalPad ? .character(KeyboardNumberPad.separator) : nil
    let rows: [[KeyKind?]] = [
      [.character("1"), .character("2"), .character("3")],
      [.character("4"), .character("5"), .character("6")],
      [.character("7"), .character("8"), .character("9")],
      [corner, .character("0"), .delete],
    ]
    var keys: [KeyboardKey] = []
    func add(_ kind: KeyKind, row: Int, frame: CGRect, hit: CGRect) {
      keys.append(
        KeyboardKey(kind: kind, row: row, frame: frame, hitFrame: hit, label: label(for: kind)))
    }
    for (row, kinds) in rows.enumerated() {
      let y = m.stripArea + CGFloat(row) * (keyHeight + gap)
      let top = row == 0 ? m.stripArea - m.rowOneReach : y - gap / 2
      let bottom = row == 3 ? m.totalHeight : y + keyHeight + gap / 2
      for (index, kind) in kinds.enumerated() {
        let column = columns[index]
        let minX = index == 0 ? 0 : column.lowerBound - gap / 2
        let maxX = index == 2 ? page.width : column.upperBound + gap / 2
        let columnWidth = column.upperBound - column.lowerBound
        let frame = CGRect(x: column.lowerBound, y: y, width: columnWidth, height: keyHeight)
        let hit = CGRect(x: minX, y: top, width: maxX - minX, height: bottom - top)
        guard row == 3, index == 0, page.showsGlobe else {
          if let kind { add(kind, row: row, frame: frame, hit: hit) }
          continue
        }
        // The blank corner holds the globe; on the decimal pad it shares it.
        guard let kind else {
          add(.globe, row: row, frame: frame, hit: hit)
          continue
        }
        let globe = CGRect(x: frame.minX, y: y, width: (columnWidth - gap) / 2, height: keyHeight)
        let halves = hit.divided(atDistance: globe.maxX + gap / 2 - minX, from: .minXEdge)
        add(.globe, row: row, frame: globe, hit: halves.slice)
        add(
          kind, row: row,
          frame: globe.offsetBy(dx: globe.width + gap, dy: 0), hit: halves.remainder)
      }
    }
    return keys
  }

  /// Upright on an iPhone Apple's pad runs edge to edge, the middle column taking the odd
  /// pixel; turned, its keycaps are centred; elsewhere on the Duo they take the letter keys'
  /// edges.
  private static func numberPadColumns(
    _ page: Page, isSplit: Bool, gap: CGFloat
  ) -> [ClosedRange<CGFloat>] {
    func even(from start: CGFloat, width: CGFloat) -> [ClosedRange<CGFloat>] {
      (0..<3).map {
        let x = start + CGFloat($0) * (width + gap)
        return x...(x + width)
      }
    }
    if isSplit {
      let width = KeyboardNumberPad.splitKeyWidth
      let end = page.width - page.inset - KeyboardNumberPad.splitRightMargin
      return even(from: end - 3 * width - 2 * gap, width: width)
    }
    if page.orientation == .landscape {
      let width = KeyboardNumberPad.landscapeKeyWidth
      return even(from: ((page.width - 3 * width - 2 * gap) / 2).rounded(), width: width)
    }
    guard page.posture == .phone else {
      return even(from: page.left, width: (page.right - page.left - 2 * gap) / 3)
    }
    let isSmall = page.phoneSize == .homeButton
    let left: CGFloat = isSmall ? 4.5 : 14.0 / 3
    let right = page.width - 6
    let pixel: CGFloat = isSmall ? 2 : 3
    let room = right - left - 2 * gap
    let side = (room / 3 * pixel).rounded(.down) / pixel
    return [
      left...(left + side), (left + side + gap)...(right - side - gap), (right - side)...right,
    ]
  }
}
