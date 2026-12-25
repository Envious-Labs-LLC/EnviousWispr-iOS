/// "were" or "we're", "shed" or "she'd", where grammar settles it. The typing model's word
/// pairs come from books, in which "were running" is common and "we are running" is not, so
/// they kept "Were running late" as typed.
@MainActor
extension AutocorrectEngine {
  /// A new clause follows these, so the next word brings its own subject: "because we're",
  /// never "because were".
  private static let clauseOpeners: Set<String> = [
    "because", "cause", "cuz", "while", "if", "since", "until", "unless", "although", "though",
    "think", "thinks", "thought", "hope", "guess", "wish", "bet", "say", "says", "said", "knows",
    "knew", "sorry", "sure", "maybe",
  ]

  /// "she" often follows these too, but so does "were" ("they came and were happy").
  private static let looseClauseOpeners: Set<String> = [
    "and", "but", "so", "that", "what", "how", "why", "where", "when", "know", "before", "after",
  ]

  static let questionWords: Set<String> = ["what", "where", "when", "how", "why"]

  /// "told him we're late": what was said follows the person it was said to.
  private static let tellingVerbs: Set<String> = [
    "tell", "tells", "told", "telling", "remind", "reminded", "warn", "warned", "promise",
    "promised", "text", "texted", "ask", "asked",
  ]
  private static let toldPeople: Set<String> = [
    "me", "you", "him", "her", "them", "everyone", "everybody", "mom", "dad",
  ]

  private static let pronouns: Set<String> = ["i", "you", "he", "she", "it", "we", "they", "who"]

  /// What follows "we're" at the start of a sentence, where "Were" would ask about someone
  /// ("Were you", "Were the kids").
  private static let weAreFollowers: Set<String> = [
    "a", "about", "all", "almost", "already", "also", "always", "an", "at", "away", "back",
    "closed", "done", "down", "excited", "finally", "fine", "gonna", "good", "great", "happy",
    "here", "home", "in", "just", "late", "lost", "never", "not", "off", "on", "only", "open",
    "out", "over", "probably", "proud", "ready", "really", "so", "sorry", "still", "stuck",
    "super", "sure", "too", "up", "very",
  ]

  /// Words in "-ing" that name a thing, so they can be what "Were" asks about.
  private static let namesInIng: Set<String> = [
    "anything", "building", "clothing", "evening", "everything", "king", "meeting", "morning",
    "nothing", "ring", "something", "spring", "string", "thing", "wedding", "wing",
  ]

  /// What follows "she'd" and hardly ever the verb or the noun "shed".
  private static let sheWouldFollowers: Set<String> = [
    "already", "always", "be", "been", "better", "call", "come", "do", "forget", "forgotten",
    "get", "give", "go", "gone", "have", "help", "just", "know", "left", "like", "love", "make",
    "need", "never", "prefer", "probably", "rather", "really", "said", "say", "see", "stop",
    "take", "tell", "told", "want",
  ]

  /// "we're" for "were" or "she'd" for "shed" when the words around it leave no other reading,
  /// else nil. `earlier` is the word before `previous`.
  static func clauseContraction(
    for word: String, earlier: String?, previous: String?, next: String, startsSentence: Bool
  ) -> String? {
    let toldSomeone =
      previous.map(toldPeople.contains) == true && earlier.map(tellingVerbs.contains) == true
    let opensClause = toldSomeone || previous.map(clauseOpeners.contains) == true
    switch word {
    case "were":
      guard !pronouns.contains(next) else { return nil }
      if opensClause { return "we're" }
      let isDoing = next.count > 4 && next.hasSuffix("ing") && !namesInIng.contains(next)
      if startsSentence { return isDoing || weAreFollowers.contains(next) ? "we're" : nil }
      let asks = previous.map(questionWords.contains) == true
      return asks && isDoing ? "we're" : nil
    case "shed":
      guard sheWouldFollowers.contains(next) else { return nil }
      let follows = opensClause || previous.map(looseClauseOpeners.contains) == true
      return startsSentence || follows ? "she'd" : nil
    default:
      return nil
    }
  }
}
