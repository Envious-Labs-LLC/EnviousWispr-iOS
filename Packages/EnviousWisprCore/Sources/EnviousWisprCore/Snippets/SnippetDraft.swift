import Foundation

/// The text of a snippet while the person edits it: a date or a time stands in it the way it looked
/// when it was put there, and is saved as what fills it in.
public enum SnippetDraft {
  /// One date or time. Each has a number of its own, so that two side by side stay two.
  public struct FillIn: Codable, Hashable, Sendable {
    public let placeholder: SnippetPlaceholder
    /// The clock goes on, and what stands in the text does not.
    let shown: String
    let id: UUID
  }

  /// Marks a stretch of the text as a fill-in. What is typed after it is plain text again.
  public enum Key: CodableAttributedStringKey {
    public typealias Value = FillIn
    public static let name = "enviouswispr.fillIn"
    public static let inheritedByAddedText = false
  }

  public static func fillIn(
    _ placeholder: SnippetPlaceholder, using values: SnippetDynamicValues
  ) -> AttributedString {
    let shown = SnippetPlaceholder.resolve(placeholder.token, using: values)
    var text = AttributedString(shown)
    text[Key.self] = FillIn(placeholder: placeholder, shown: shown, id: UUID())
    return text
  }

  /// A saved snippet, ready to be edited.
  public static func text(
    of expansion: String, using values: SnippetDynamicValues
  ) -> AttributedString {
    SnippetPlaceholder.pieces(of: expansion).reduce(into: AttributedString()) { text, piece in
      if let placeholder = piece.placeholder {
        text += fillIn(placeholder, using: values)
      } else {
        text += AttributedString(piece.text)
      }
    }
  }

  /// What is saved of it.
  public static func expansion(of text: AttributedString) -> String {
    text.runs[Key.self].reduce(into: "") { expansion, run in
      expansion += run.0?.placeholder.token ?? String(text[run.1].characters)
    }
  }

  /// One tap on delete takes a fill-in away whole: the rest of it would be saved as one again.
  /// False when there was nothing to take away.
  @discardableResult public static func removeBroken(from text: inout AttributedString) -> Bool {
    let broken = text.runs[Key.self].compactMap { fillIn, range in
      fillIn.map { String(text[range].characters) == $0.shown } == false ? range : nil
    }
    for range in broken.reversed() { text.removeSubrange(range) }
    return !broken.isEmpty
  }
}
