/// "were" or "we're", "shed" or "she'd", and "well" two words back, where grammar settles it. The
/// typing model's word pairs come from books, in which "were running" is common and "we are
/// running" is not, so they kept "Were running late" as typed.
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

  static let pronouns: Set<String> = ["i", "you", "he", "she", "it", "we", "they", "who"]

  /// What follows "we're" at the start of a sentence, where "Were" would ask about someone
  /// ("Were you", "Were the kids"). Not "a" or "all": "Were all the doors locked".
  private static let weAreFollowers: Set<String> = [
    "about", "almost", "already", "also", "always", "at", "away", "back",
    "closed", "done", "down", "excited", "finally", "fine", "gonna", "good", "great", "happy",
    "here", "home", "in", "just", "late", "lost", "never", "not", "off", "on", "only", "open",
    "out", "over", "probably", "proud", "ready", "really", "so", "sorry", "still", "stuck",
    "super", "sure", "too", "up", "very",
  ]

  /// Words that may come before "we're" at a sentence's start ("yeah, we're coming"), and the
  /// ones of them after which it says what someone is doing. "so were shipping costs higher"
  /// is a question, so "so", "and" and "but" are not among those.
  static let leadWords: Set<String> = [
    "yeah", "yes", "no", "ok", "okay", "oh", "hey", "wait", "so", "and", "but", "now", "today",
    "tonight", "tomorrow",
  ]
  private static let greetingWords: Set<String> = [
    "yeah", "yes", "no", "ok", "okay", "oh", "hey", "wait", "today", "tonight", "tomorrow",
  ]

  /// Two words before "were" after which "we're" follows ("looks like we're").
  private static let phrasesBeforeWeAre: Set<String> = [
    "looks like", "sounds like", "seems like", "feels like", "turns out", "turned out",
    "pretty sure", "im sure", "i'm sure", "not sure", "dont worry", "don't worry",
    "cant believe", "can't believe",
  ]

  /// Words in "-ing" that describe, so "today were amazing" is not about what we are doing.
  private static let describingInIng: Set<String> = [
    "amazing", "annoying", "boring", "charming", "confusing", "disappointing", "exciting",
    "exhausting", "frustrating", "interesting", "outstanding", "relaxing", "surprising",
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

  /// Whether a new clause begins after `previous`. `inFirstClause` says that `previous` is
  /// the sentence's first or second word, where a thinking verb opens one.
  static func opensClause(earlier: String?, previous: String?, inFirstClause: Bool) -> Bool {
    let toldSomeone =
      previous.map(toldPeople.contains) == true && earlier.map(tellingVerbs.contains) == true
    return toldSomeone || previous.map(clauseOpeners.contains) == true
      || inFirstClause && previous.map(thinkingVerbs.contains) == true
  }

  /// "we're" or "we'll" for the word two back, now that "all set", a predicate+preposition
  /// tail ("supposed to", "interested in"), or "figure it" follows it at the start of a clause.
  static func clauseContraction(for word: String, middle: String, third: String) -> String? {
    switch word {
    case "were" where middle == "all":
      let settled = ["set", "good", "here", "ready", "done", "going", "doing", "fine"]
      return settled.contains(third) ? "we're" : nil
    case "were" where middle == "supposed" || middle == "able":
      return third == "to" ? "we're" : nil
    case "were" where middle == "headed":
      return ["to", "out", "home", "back", "in"].contains(third) ? "we're" : nil
    case "were" where middle == "glad" || middle == "thrilled":
      return ["to", "you", "you're", "we", "that"].contains(third) ? "we're" : nil
    case "were" where middle == "interested":
      return third == "in" ? "we're" : nil
    case "were" where middle == "available":
      return [
        "to", "for", "now", "today", "tomorrow", "anytime", "after", "before", "until", "on",
        "at", "this",
      ].contains(third) ? "we're" : nil
    case "were" where middle == "concerned":
      return ["about", "that", "for", "with", "by"].contains(third) ? "we're" : nil
    case "were" where middle == "prepared":
      return ["to", "for"].contains(third) ? "we're" : nil
    case "were" where middle == "satisfied":
      return ["with", "by", "that"].contains(third) ? "we're" : nil
    case "were" where middle == "eligible" || middle == "qualified":
      return ["for", "to"].contains(third) ? "we're" : nil
    case "were" where middle == "involved":
      return ["in", "with"].contains(third) ? "we're" : nil
    case "were" where middle == "affected":
      return third == "by" ? "we're" : nil
    case "were" where middle == "tired":
      return third == "of" ? "we're" : nil
    case "were" where middle == "worried":
      return ["about", "that", "for"].contains(third) ? "we're" : nil
    case "well" where middle == "figure":
      return ["it", "something", "out"].contains(third) ? "we'll" : nil
    default:
      return nil
    }
  }

  /// "we're" for "were" or "she'd" for "shed" when the words around it leave no other reading,
  /// else nil. `earlier` is the word before `previous`; `inFirstClause` says that `previous`
  /// is the sentence's first or second word. `lead` is the word before `word` when only
  /// `leadWords` stand between the sentence's start and `word`.
  static func clauseContraction(
    for word: String, earlier: String?, previous: String?, next: String, startsSentence: Bool,
    inFirstClause: Bool, lead: String?
  ) -> String? {
    let opensClause = opensClause(
      earlier: earlier, previous: previous, inFirstClause: inFirstClause)
    switch word {
    case "were":
      guard !pronouns.contains(next) else { return nil }
      let isDoing = next.count > 4 && next.hasSuffix("ing") && !namesInIng.contains(next)
      let isDoingIt = isDoing && !describingInIng.contains(next)
      let isStanceOpener = earlier == nil && (previous == "sorry" || previous == "maybe")
      if opensClause && !isStanceOpener { return "we're" }
      if isStanceOpener && (weAreFollowers.contains(next) || isDoingIt) { return "we're" }
      if startsSentence { return isDoing || weAreFollowers.contains(next) ? "we're" : nil }
      let phrase = [earlier, previous].compactMap { $0 }.joined(separator: " ")
      if let lead, weAreFollowers.contains(next) || isDoingIt && greetingWords.contains(lead) {
        return "we're"
      }
      if phrasesBeforeWeAre.contains(phrase), isDoingIt || weAreFollowers.contains(next) {
        return "we're"
      }
      // "guess what we're having", but "what were shipping costs" and "why were ...".
      let isAsked = earlier == nil
      return isDoing && !isAsked && ["what", "where", "when"].contains(previous) ? "we're" : nil
    case "lets":
      guard !Self.letsObjects.contains(next), Self.letsVerbFollowers.contains(next) else {
        return nil
      }
      if let previous,
        Self.thirdPersonLetsSubjects.contains(previous)
          || Self.leftContractionBlockers.contains(previous)
      {
        return nil
      }
      let allowsLets =
        startsSentence
        || (lead != nil
          && previous.map {
            Self.chatClauseOpeners.contains($0) || Self.letsLeadConjunctions.contains($0)
          } == true)
      return allowsLets ? "let's" : nil
    case "shed":
      guard sheWouldFollowers.contains(next) else { return nil }
      let follows = opensClause || previous.map(looseClauseOpeners.contains) == true
      return startsSentence || follows ? "she'd" : nil
    default:
      return nil
    }
  }
}
