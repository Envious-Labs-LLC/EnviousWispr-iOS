import Foundation

/// "its" or "it's", decided by what follows and by nothing else: the typing model's word pairs
/// chose "it's" in front of things "it" owns ("its left side").
@MainActor
extension AutocorrectEngine {
  /// After these, "its" owns what follows ("on its way", "got its first update").
  private static let itsOwnedAfter: Set<String> = [
    "about", "at", "blew", "blows", "by", "despite", "did", "do", "does", "doing", "during",
    "earned", "earns", "for", "found", "from", "gave", "gets", "gives", "got", "had", "has",
    "hate", "hated", "hates", "in", "into", "keeps", "kept", "liked", "lose", "loses", "lost",
    "love", "loved", "loves", "made", "makes", "miss", "missed", "misses", "of", "on", "reached",
    "reaches", "showed", "shows", "takes", "to", "took", "with", "within", "without",
  ]

  /// No thing that is owned starts with these, so "its" before one is "it's".
  private static let itIsAlone: Set<String> = [
    "a", "actually", "almost", "also", "an", "been", "called", "definitely", "for", "gonna",
    "gotta", "her", "him", "his", "literally", "me", "my", "not", "nothing", "ok", "okay", "our",
    "pouring", "probably", "raining", "really", "snowing", "something", "such", "that", "the",
    "their", "them", "there", "this", "us", "what", "when", "where", "why", "you", "your",
  ]

  /// After a thinking verb or "because" and the like, these say what "it" is.
  private static let itIsPredicates: Set<String> = [
    "broken", "cool", "done", "fine", "great", "happening", "important", "impossible", "late",
    "ok", "okay", "over", "possible", "ready",
  ]

  /// These say what "it" is before punctuation ("its fine.") or a word in
  /// `afterAdjective`.
  private static let itIsAdjectives: Set<String> = [
    "amazing", "annoying", "awesome", "bad", "best", "better", "broken", "clean", "clear", "cold",
    "connected", "cool", "crazy", "critical", "crowded", "crucial", "difficult", "done", "early",
    "easier", "easy", "empty", "essential", "fair", "fast", "fine", "free", "fresh", "fun",
    "funny", "good", "great", "hard", "hot", "important", "impossible", "interesting", "late",
    "louder", "necessary", "nice", "obvious", "over", "possible", "ready", "sad", "safe",
    "serious", "sick", "slow", "super", "true", "unfortunate", "unnecessary", "useful", "warm",
    "weird", "worse", "worth", "wrong",
  ]

  /// More that does so before punctuation ("its me!").
  private static let itIsAtTheEnd: Set<String> = [
    "here", "me", "not", "off", "ok", "okay", "on", "out", "over", "raining", "snowing", "there",
    "time", "true", "up", "us", "you",
  ]

  private static let afterAdjective: Set<String> = [
    "because", "but", "cause", "enough", "for", "he", "how", "i", "if", "she", "than", "that",
    "they", "to", "we", "when", "you",
  ]

  /// Words that only describe, never name a thing, so a small word after one
  /// leaves nothing for "its" to own ("its cold and rainy"). "right", "best", "good"
  /// and the like also name things ("its right to exist").
  private static let describingWords: Set<String> = [
    "amazing", "annoying", "awesome", "awful", "beautiful", "better", "booked", "boring", "broken",
    "busy", "cheap", "chilly", "clear", "closed", "cloudy", "cold", "cool", "crazy", "crowded",
    "cute", "difficult", "done", "early", "easy", "exciting", "expensive", "fine", "fixed",
    "freezing", "funny", "gorgeous", "great", "hilarious", "horrible", "hot", "huge", "humid",
    "important", "impossible", "interesting", "late", "loud", "lovely", "nice", "normal",
    "obvious", "odd", "ok", "okay", "open", "over", "packed", "perfect", "possible", "quiet",
    "rainy", "rare", "ready", "rough", "rude", "sad", "silly", "snowy", "sold", "sorted",
    "strange", "sunny", "terrible", "tiny", "tough", "tricky", "unfair", "warm", "weird", "windy",
    "wonderful", "worse",
  ]

  /// What may follow a describing word, besides `afterAdjective`.
  private static let smallWords: Set<String> = [
    "a", "and", "at", "here", "in", "now", "on", "out", "right", "so", "the", "there", "today",
    "tonight",
  ]

  /// "and" also joins two describing words before a thing ("its hot and cold
  /// taps"), so it counts only where "its" starts what is said, after one of these.
  private static let andStarts: Set<String> = [
    "but", "hey", "no", "oh", "ok", "okay", "so", "wait", "well", "yeah", "yes",
  ]

  /// "its" with the word after it and the one after that: "its time to".
  private static let itIsPairs: [String: Set<String>] = [
    "about": ["time", "to"],
    "all": [
      "a", "about", "an", "because", "done", "empty", "gone", "good", "i", "in", "just", "my",
      "on", "over", "right", "so", "the", "there", "they", "very", "we", "your",
    ],
    "already": [
      "a", "an", "been", "done", "gone", "happening", "here", "in", "late", "on", "over", "so",
      "sold", "the", "time", "too",
    ],
    "always": ["a", "an", "been", "going", "got", "like", "raining", "so", "something", "the"],
    "coming": ["along", "back", "from", "in", "off", "out", "soon", "to", "together", "up"],
    "freezing": ["here", "in", "out", "outside", "today", "tonight"],
    "going": [
      "alright", "badly", "fine", "good", "great", "ok", "okay", "pretty", "really", "slow",
      "slowly", "smoothly", "so", "to", "well",
    ],
    "in": ["a", "an", "her", "here", "his", "my", "our", "the", "their", "there", "your"],
    "kind": ["of"],
    "like": [
      "a", "almost", "an", "he", "i", "it", "its", "my", "our", "really", "she", "so", "that",
      "the", "there", "they", "this", "totally", "we", "what", "when", "you", "your",
    ],
    "looking": ["at", "bad", "better", "fine", "good", "great", "like", "pretty", "so"],
    "making": ["a", "her", "him", "it", "me", "my", "sense", "so", "the", "them", "us", "you"],
    "more": ["about", "like", "of", "than"],
    "no": [
      "big", "biggie", "deal", "fun", "good", "joke", "longer", "one", "problem", "secret",
      "surprise", "use", "wonder",
    ],
    "on": [
      "a", "an", "her", "him", "his", "me", "my", "our", "the", "their", "them", "there", "us",
      "you", "your",
    ],
    "only": [
      "a", "an", "because", "been", "going", "gonna", "if", "like", "me", "the", "us", "when",
      "you",
    ],
    "pretty": [
      "bad", "clear", "cool", "easy", "funny", "good", "hard", "late", "much", "nice", "sad",
      "sure",
    ],
    "sort": ["of"],
    "still": [
      "a", "an", "going", "here", "in", "not", "on", "so", "the", "there", "too", "up", "waiting",
      "working",
    ],
    "supposed": ["to"],
    "time": ["for", "to"],
    "very": [
      "annoying", "bad", "clear", "close", "cold", "cool", "difficult", "early", "easy", "far",
      "fun", "funny", "good", "hard", "helpful", "hot", "important", "interesting", "late", "loud",
      "much", "nice", "quiet", "sad", "significant", "simple", "specific", "useful", "weird",
    ],
    "working": ["again", "and", "as", "fine", "for", "great", "just", "now", "on", "properly"],
  ]

  /// The same, for words settled by any third word but these.
  private static let itIsUnless: [String: Set<String>] = [
    "getting": ["started"],
    "how": ["to"],
    "just": ["deserts", "desserts", "reward", "rewards"],
    "never": ["ending"],
    "so": ["called"],
    "too": [],
  ]

  /// A day, a month or a part of one: "its already december", "its finally friday".
  private static let dates: Set<String> = [
    "afternoon", "april", "august", "autumn", "dark", "december", "evening", "fall", "february",
    "friday", "january", "july", "june", "march", "may", "midnight", "monday", "morning", "night",
    "noon", "november", "october", "saturday", "september", "spring", "summer", "sunday",
    "thursday", "tuesday", "wednesday", "winter",
  ]

  /// "its time to" and "its best to" are "it's" only where a clause starts: "cut its
  /// time to market", "saved its best for last".
  private static let clauseStarts: Set<String> = [
    "actually", "although", "and", "because", "believe", "but", "cause", "finally", "guess", "hey",
    "hope", "if", "like", "maybe", "no", "now", "oh", "ok", "okay", "since", "so", "sorry", "then",
    "think", "though", "unless", "until", "wait", "well", "when", "while", "yeah", "yes",
  ]

  /// Whether "its" is "it's" now that `next` follows it. `beforeMark`: punctuation closes `next`.
  /// `opensClause`: a new clause begins at "its".
  static func itsIsItIs(
    earlier: String?, previous: String?, next: String, beforeMark: Bool, opensClause: Bool
  ) -> Bool {
    if let previous, itsOwnedAfter.contains(previous) { return false }
    if itIsAlone.contains(next) { return true }
    let soundsSo =
      previous == "like"
      && ["feel", "feels", "looks", "seems", "sounds"].contains(earlier)
    if itIsPredicates.contains(next),
      opensClause || previous == "when" || previous == "whether" || soundsSo
    {
      return true
    }
    if next == "best", !(previous.map(clauseStarts.contains) ?? true) { return false }
    return beforeMark
      && (itIsAdjectives.contains(next) || itIsPredicates.contains(next)
        || itIsAtTheEnd.contains(next))
  }

  /// The same two words on: `middle` alone did not settle it, and `third` now follows.
  static func itsIsItIs(previous: String?, middle: String, third: String) -> Bool {
    if let previous, itsOwnedAfter.contains(previous) { return false }
    let startsClause = previous.map(clauseStarts.contains) ?? true
    if middle == "time" || middle == "best", !startsClause { return false }
    let joinsTwo = third == "and" && !(previous.map(andStarts.contains) ?? true)
    if describingWords.contains(middle), !joinsTwo, !(middle == "cold" && third == "in"),
      afterAdjective.contains(third) || smallWords.contains(third)
    {
      return true
    }
    if middle == "already" || middle == "finally", dates.contains(third) { return true }
    if let others = itIsUnless[middle] { return !others.contains(third) }
    if itIsPairs[middle]?.contains(third) == true { return true }
    return itIsAdjectives.contains(middle) && afterAdjective.contains(third)
  }
}
