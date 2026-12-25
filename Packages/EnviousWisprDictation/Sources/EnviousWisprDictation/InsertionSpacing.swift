/// Joins dictated text to what is already in the field.
public enum InsertionSpacing {
  public static func text(_ text: String, after before: String?) -> String {
    guard let last = before?.last, !last.isWhitespace, let first = text.first else { return text }
    if "([{\u{201C}\u{2018}\"'/@#$".contains(last) { return text }
    if ".,;:!?)]}%".contains(first) { return text }
    return " " + text
  }
}
