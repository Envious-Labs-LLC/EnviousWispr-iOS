/// Joins dictated text to what is already in the field.
public enum InsertionSpacing {
  public static func text(
    _ text: String, after before: String?, leadingDotIsPartOfWord: Bool = false
  ) -> String {
    guard let last = before?.last, !last.isWhitespace,
      let first = text.first, !first.isWhitespace
    else { return text }
    if "([{\u{201C}\u{2018}\"'/@#$".contains(last) { return text }
    if ".,;:!?)]}%".contains(first), !(first == "." && leadingDotIsPartOfWord) { return text }
    if isUnspaced(last), isUnspaced(first) || isWidePunctuation(last) { return text }
    return " " + text
  }

  /// Chinese, Japanese, Thai, Lao, Khmer and Burmese put no space between sentences. Korean does.
  private static func isUnspaced(_ character: Character) -> Bool {
    guard let value = character.unicodeScalars.first?.value else { return false }
    return switch value {
    case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x4DBF,
      0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF:
      true
    default:
      false
    }
  }

  /// Such as "\u{3002}" and "\u{FF01}", which carry their own room.
  private static func isWidePunctuation(_ character: Character) -> Bool {
    "\u{3001}\u{3002}\u{300D}\u{300F}\u{3011}\u{FF01}\u{FF09}\u{FF0C}\u{FF0E}\u{FF1A}\u{FF1B}\u{FF1F}"
      .contains(character)
  }
}
