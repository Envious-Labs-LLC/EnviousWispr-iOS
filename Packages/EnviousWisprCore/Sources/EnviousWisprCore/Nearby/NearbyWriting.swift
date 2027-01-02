import Foundation

/// What the text around the cursor does for words about to be typed there: a name already written
/// is spelled the same way, and a letter's spoken greeting and sign-off get their own lines.
///
/// Call it as the words are typed, on the iPhone, and keep nothing: the text around the cursor
/// must not reach a cloud service, the history or a file.
public enum NearbyWriting {
  public struct Surroundings: Sendable {
    public var before: String
    public var selected: String
    public var after: String
    /// A box a letter can be written in, not one for a search, an address or a number.
    public var takesLetters: Bool

    public init(before: String, selected: String = "", after: String = "", takesLetters: Bool) {
      self.before = before
      self.selected = selected
      self.after = after
      self.takesLetters = takesLetters
    }
  }

  public static func startsWithDotfile(_ text: String) -> Bool {
    NearbyFileNames.startsWithDotfile(text)
  }

  public static func text(
    _ words: String, in around: Surroundings, locale: Locale, savedWords: [String] = []
  ) -> String {
    guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return words }
    let language = locale.language.languageCode?.identifier
    let withFiles = preservingNonEmpty(
      fileNamed(words, around, language: language, savedWords: savedWords),
      fallback: words
    )
    let withNames = preservingNonEmpty(
      named(withFiles, around, language: language, savedWords: savedWords),
      fallback: withFiles
    )
    return preservingNonEmpty(
      laidOut(withNames, around, language: language),
      fallback: withNames
    )
  }

  private static func preservingNonEmpty(_ transformed: String, fallback: String) -> String {
    transformed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : transformed
  }

  /// English only, and only in a box that takes letters: visible file names stay untouched in
  /// search, address, or number fields, and user-saved words always win.
  private static func fileNamed(
    _ words: String, _ around: Surroundings, language: String?, savedWords: [String]
  ) -> String {
    guard language == "en", around.takesLetters else { return words }
    let fileNames = NearbyFileNames(texts: [around.before, around.selected, around.after])
    return fileNames.applying(to: words, saved: savedWords)
  }

  /// English only: other languages capitalize ordinary words.
  private static func named(
    _ words: String, _ around: Surroundings, language: String?, savedWords: [String]
  ) -> String {
    guard language == "en" else { return words }
    let names = NearbyNames.pick(
      from: [around.before, around.selected, around.after],
      ordinaryWords: OrdinaryEnglishWords.shared
    ).filter { !NearbyFileNames.conflictsWithSaved($0, savedWords: savedWords) }
    guard !names.isEmpty else { return words }
    // The dictionary's own matching, which never replaces a word that is itself a word or a name.
    return TextCleanup(
      dictionary: names.map { CustomWordEntry(word: $0) },
      options: TextCleanupOptions(
        language: "en", removeFillers: false, spokenPunctuation: false, normalizeText: false)
    ).clean(words)
  }

  /// The keyboard is not told which app it is in, so both a greeting and a sign-off have to be
  /// spoken: with only one, a chat message would be torn in two.
  private static func laidOut(
    _ words: String, _ around: Surroundings, language: String?
  ) -> String {
    guard around.takesLetters,
      around.before.last.map(\.isNewline) ?? true, around.after.first.map(\.isNewline) ?? true
    else { return words }
    // Words that waited, or came from the app, can be in another language than this keyboard's.
    let own = EmailEnvelope.Language(code: language)
    for language in (own.map { [$0] } ?? []) + EmailEnvelope.Language.allCases.filter({ $0 != own })
    {
      guard EmailEnvelope.layout(words, language: language, endsLine: false) != nil,
        let layout = EmailEnvelope.layout(words, language: language), layout.hasSignOff
      else { continue }
      return layout.text
    }
    return words
  }
}
