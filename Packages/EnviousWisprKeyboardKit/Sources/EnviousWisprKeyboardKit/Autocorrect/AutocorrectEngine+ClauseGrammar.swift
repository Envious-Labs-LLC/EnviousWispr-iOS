/// "were" or "we're", "shed" or "she'd", where grammar settles it. The typing model's word
/// pairs come from books, in which "were running" is common and "we are running" is not, so
/// they kept "Were running late" as typed.
@MainActor
extension AutocorrectEngine {
  /// A new clause follows these, so the next word brings its own subject: "because we're",
  /// never "because were".
  private static let clauseOpeners: Set<String> = [
    "because", "cause", "cuz", "while", "if", "since", "until", "unless", "although", "though",
    "sorry", "maybe",
  ]

  /// So does it after these, but only in the sentence's own first clause ("I thought we're"):
  /// in "the people I thought were coming" the word before "I" is what "were" belongs to.
  private static let thinkingVerbs: Set<String> = [
    "think", "thinks", "thought", "hope", "guess", "wish", "bet", "say", "says", "said", "knows",
    "knew",
  ]

  /// "she'd" often follows these. Not "and" or "that": "dogs that shed like crazy".
  private static let looseClauseOpeners: Set<String> = [
    "but", "so", "what", "how", "why", "where", "when", "know", "before", "after",
  ]

  static let questionWords: Set<String> = ["what", "where", "when", "how", "why"]

  /// "told him we're late": what was said follows the person it was said to. Not "me" or
  /// "you": "the people you told me were coming".
  private static let tellingVerbs: Set<String> = [
    "tell", "tells", "told", "telling", "remind", "reminded", "warn", "warned", "promise",
    "promised", "text", "texted",
  ]
  private static let toldPeople: Set<String> = [
    "him", "her", "them", "everyone", "everybody", "mom", "dad",
  ]

  private static let pronouns: Set<String> = ["i", "you", "he", "she", "it", "we", "they", "who"]

  /// What follows "we're" at the start of a sentence, where "Were" would ask about someone
  /// ("Were you", "Were the kids"). Not "a" or "all": "Were all the doors locked".
  private static let weAreFollowers: Set<String> = [
    "about", "almost", "already", "also", "always", "at", "away", "back",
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
    "get", "give", "go", "gone", "have", "help", "know", "left", "like", "love", "make",
    "need", "never", "prefer", "probably", "rather", "really", "said", "say", "see", "stop",
    "take", "tell", "told", "want",
  ]

  /// "we're" for "were" or "she'd" for "shed" when the words around it leave no other reading,
  /// else nil. `earlier` is the word before `previous`; `inFirstClause` says that `previous`
  /// is the sentence's first or second word.
  static func clauseContraction(
    for word: String, earlier: String?, previous: String?, next: String, startsSentence: Bool,
    inFirstClause: Bool
  ) -> String? {
    let toldSomeone =
      previous.map(toldPeople.contains) == true && earlier.map(tellingVerbs.contains) == true
    let opensClause =
      toldSomeone || previous.map(clauseOpeners.contains) == true
      || inFirstClause && previous.map(thinkingVerbs.contains) == true
    switch word {
    case "were":
      guard !pronouns.contains(next) else { return nil }
      if opensClause { return "we're" }
      let isDoing = next.count > 4 && next.hasSuffix("ing") && !namesInIng.contains(next)
      if startsSentence { return isDoing || weAreFollowers.contains(next) ? "we're" : nil }
      // "guess what we're having", but "what were shipping costs" and "why were ...".
      let isAsked = earlier == nil
      return isDoing && !isAsked && ["what", "where", "when"].contains(previous) ? "we're" : nil
    case "shed":
      guard sheWouldFollowers.contains(next) else { return nil }
      let follows = opensClause || previous.map(looseClauseOpeners.contains) == true
      return startsSentence || follows ? "she'd" : nil
    default:
      return nil
    }
  }
}
