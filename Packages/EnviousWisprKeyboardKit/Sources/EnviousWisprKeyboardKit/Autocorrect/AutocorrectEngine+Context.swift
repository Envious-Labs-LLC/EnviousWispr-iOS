import UIKit

/// English words chosen by the words around them rather than as typos: the same letters
/// with and without an apostrophe ("id" or "I'd", "were" or "we're", "well" or "we'll"),
/// and words that sound alike ("your", "there", "then"). "its" or "it's" is not chosen here:
/// see `itsIsItIs`.
@MainActor
extension AutocorrectEngine {
  static let contextGroups: [[String]] = [
    ["id", "I'd"], ["ill", "I'll"], ["hell", "he'll"], ["shell", "she'll"],
    ["wed", "we'd"], ["well", "we'll"], ["were", "we're"],
    ["your", "you're"], ["there", "their", "they're"], ["then", "than"],
  ]

  /// The typing model's word pairs barely spell contractions (its books split "I'd" into
  /// "I" and "'d"), so a contraction is scored as the words it stands for.
  static let contractionWords: [String: [[String]]] = [
    "i'd": [["i", "would"], ["i", "had"]], "i'll": [["i", "will"]], "he'll": [["he", "will"]],
    "she'll": [["she", "will"]], "we'd": [["we", "would"], ["we", "had"]],
    "we'll": [["we", "will"]], "we're": [["we", "are"]], "it's": [["it", "is"], ["it", "has"]],
    "you're": [["you", "are"]], "they're": [["they", "are"]],
  ]

  private static let contextGroupOf: [String: [String]] = {
    var out: [String: [String]] = [:]
    for group in contextGroups { for word in group { out[word.lowercased()] = group } }
    return out
  }()

  static let contextMargin = (previous: 3.0, retroactive: 3.0)
  static let contextLetterMargin = (previous: 6.0, retroactive: 3.0)
  private static let contextUnknownCost = 15.0
  private static let contextSentenceStart = 3.0
  private static let contextMissingFollower = 5.0
  private static let contextRichFollowers: Set<String> = ["will", "would", "had"]

  /// Inverted nominative subjects that follow auxiliaries in questions ("Were you", "Will we"),
  /// never a contraction whose subject is already bound ("*we're you", "*we'll we").
  private static let invertedSubjects: Set<String> = ["i", "you", "he", "she", "we", "they"]

  /// Prenominal adjectives that start past-tense "Were …?" questions ("Were interested
  /// buyers…", "Were available spots…") on Space or `?`, while still allowing short
  /// statement replies ("Were available.", "Were interested!", "Were concerned.") to
  /// contract to "We're …".
  private static let wereQuestionAdjectives: Set<String> = [
    "affected", "available", "concerned", "eligible", "interested", "involved", "prepared",
    "present", "qualified", "satisfied", "supposed", "tired", "worried",
  ]

  /// Determiners, subjects, and prenominal adjectives that start past-tense "Were …?"
  /// questions ("Were the doors…", "Were there any…", "Were interested buyers…",
  /// "Were available spots…") rather than "We're …". Predicate uses with complements
  /// ("were interested in", "were available to") are promoted on the third word in
  /// `clauseContraction(for:middle:third:)`.
  private static let wereQuestionFollowers: Set<String> = wereQuestionAdjectives.union([
    "you", "they", "we", "there", "these", "those", "the", "your", "their",
    "his", "her", "my", "our", "all", "any", "both", "most", "some", "many", "two", "three",
    "people", "things",
  ])

  /// Sentence-initial discourse continuations after "Well …" ("Well then", "Well no",
  /// "Well actually") when typed without a comma.
  private static let wellDiscourseFollowers: Set<String> = [
    "yes", "no", "yeah", "nope", "nah", "ok", "okay", "then", "now", "maybe",
    "anyway", "actually", "honestly", "obviously", "clearly", "basically", "technically",
    "apparently", "though",
  ]

  /// Prepositions, articles, and possessives before a noun or possessive ("in its place",
  /// "the id", "my shell"), where a finite pronoun contraction cannot stand.
  static let leftContractionBlockers: Set<String> = [
    "in", "on", "at", "of", "with", "by", "from", "into", "within", "without",
    "during", "despite", "the", "a", "an", "my", "your", "his", "her", "our",
    "their", "its", "these", "those",
    // A modal or infinitival marker takes a bare verb, never a second finite
    // subject+verb contraction ("will wed her", "can well imagine", "to wed").
    "can", "could", "will", "would", "shall", "should", "may", "might", "must", "to",
  ]

  /// "let's" takes a verb, so before who or what is let the word is "lets".
  static let letsObjects: Set<String> = [
    "a", "an", "anyone", "her", "him", "his", "it", "me", "my", "our", "people", "someone", "the",
    "their", "them", "us", "users", "you", "your",
  ]

  /// Everyday action verbs that follow "let's" in conversational clauses.
  static let letsVerbFollowers: Set<String> = [
    "ask", "be", "begin", "bring", "buy", "call", "check", "clean", "come", "cook", "dm", "do",
    "drive", "eat", "email", "figure", "find", "finish", "fix", "forget", "get", "give", "go",
    "grab", "hang", "have", "head", "hear", "help", "hit", "hold", "hope", "keep", "know",
    "leave", "let", "listen", "look", "make", "meet", "move", "open", "order", "pack", "pay",
    "pick", "plan", "play", "put", "read", "run", "save", "say", "see", "send", "set", "share",
    "show", "sit", "skip", "sleep", "split", "start", "stay", "stop", "study", "take", "talk",
    "tell", "text", "thank", "think", "try", "turn", "use", "visit", "wait", "walk", "watch",
    "work", "write",
  ]

  /// Third-person subjects that take finite verb "lets" ("he lets me", "this lets anyone").
  static let thirdPersonLetsSubjects: Set<String> = [
    "he", "she", "it", "that", "this", "what", "who", "which", "someone", "somebody",
    "everyone", "everybody", "anyone", "anybody", "nobody", "noone",
  ]

  /// Lead conjunctions after which "let's <verb>" begins a conversational clause ("so lets go").
  static let letsLeadConjunctions: Set<String> = ["so", "and", "but", "then", "now"]

  /// Words "I'd" comes before (verbs and adverbs that cannot follow the noun "id").
  private static let wouldOrHadFollowers: Set<String> = [
    "actually", "agree", "already", "also", "always", "appreciate", "ask", "assume", "be", "been",
    "bet", "better", "book", "bring", "buy", "call", "clean", "come", "cook", "definitely", "dm",
    "do", "done", "drink", "drive", "drop", "eat", "email", "enjoy", "expect", "feel", "figure",
    "find", "finish", "fix", "fly", "forgotten", "get", "give", "gladly", "go", "gone", "gotten",
    "grab", "guess", "happily", "hate", "have", "hear", "help", "hold", "honestly", "hope",
    "imagine", "join", "just", "keep", "know", "learn", "leave", "let", "like", "listen",
    "literally", "live", "look", "lose", "love", "make", "mean", "meet", "miss", "move", "need",
    "never", "not", "offer", "open", "order", "pass", "pay", "personally", "pick", "ping", "plan",
    "play", "prefer", "probably", "put", "rather", "read", "really", "recommend", "remember",
    "reply", "run", "said", "save", "say", "see", "seen", "sell", "send", "share", "show", "sit",
    "skip", "sleep", "speak", "spend", "stand", "start", "stay", "still", "stop", "study",
    "suggest", "take", "talk", "tell", "text", "thank", "think", "thought", "totally", "trust",
    "try", "turn", "understand", "use", "visit", "wait", "walk", "want", "watch", "wear", "win",
    "wonder", "work", "write",
  ]

  /// Conversational openers after which "I", "we", "he", or "she" begins a new clause even
  /// when the book bigram model lacks the pair ("ok ill call", "ok hell be", "yeah shell call").
  static let chatClauseOpeners: Set<String> = [
    "ok", "okay", "hey", "yeah", "yes", "no", "oh", "wait", "sorry", "sure", "btw",
    "actually", "honestly", "maybe",
  ]

  /// Everyday modern verbs that follow "I'll" / "we'll" / "he'll" / "she'll" even when absent
  /// from book bigrams after "will".
  static let iWillModernFollowers: Set<String> = [
    "text", "email", "dm", "ping", "slack", "message", "facetime", "zoom", "grab", "join", "reply",
  ]

  /// What follows "id" when it is the word itself (an identifier or a card).
  private static let idNounFollowers: Set<String> = [
    "a", "an", "and", "are", "as", "card", "check", "column", "field", "for", "from", "identifies",
    "in", "is", "isnt", "label", "matches", "number", "of", "on", "or", "so", "system", "that",
    "the", "to", "value", "was", "with",
  ]

  /// "she'll" likewise: "shell" is also a thing ("shell script").
  private static let sheWillFollowers: Set<String> = [
    "also", "ask", "be", "call", "come", "definitely", "do", "find", "get", "go", "have", "just",
    "know", "let", "like", "likely", "love", "make", "meet", "need", "never", "not", "probably",
    "say", "see", "take", "tell", "text", "try", "want",
  ]

  /// Words "ill" describes ("ill health"), so "I'll" may be taken back before them.
  private static let illNounFollowers: Set<String> = [
    "advised", "conceived", "effects", "equipped", "fame", "fate", "fated", "feeling", "feelings",
    "fitting", "gains", "gotten", "health", "humor", "humour", "luck", "manners", "prepared",
    "repute", "suited", "temper", "timed", "treatment", "use", "will", "wind",
  ]

  /// Whether `token`, at the end of `before`, starts a sentence.
  static func startsSentence(before: String, token: String) -> Bool {
    let rest = before.hasSuffix(token) ? String(before.dropLast(token.count)) : before
    return AutoCapitalization.shouldCapitalize(mode: .sentences, before: rest, hasText: true)
  }

  private static func calibratedPairCost(
    of word: String, after previous: String?, model: TypingDecoderModel
  ) -> Double {
    model.calibratedPairCost(of: word, after: previous, unknownCost: contextUnknownCost)
  }

  /// Forward (single-word, `next == nil`) context cost with internal contraction bigram `u2 | u1`.
  private func forwardContextCost(
    _ word: String, previous: String?, startsSentence: Bool, model: TypingDecoderModel
  ) -> Double {
    let lower = word.lowercased()
    let expanded = Self.contractionWords[lower]
    var best = Double.infinity
    for words in expanded ?? [[lower]] {
      var cost = Self.calibratedPairCost(of: words[0], after: previous, model: model)
      for k in words.indices.dropFirst() {
        cost += Self.calibratedPairCost(of: words[k], after: words[k - 1], model: model)
      }
      best = min(best, cost)
    }
    return expanded != nil && startsSentence ? best - Self.contextSentenceStart : best
  }

  private static func isModernWillCandidate(
    literalLower: String, candidateLower: String, next: String, model: TypingDecoderModel
  ) -> Bool {
    ["i'll", "he'll", "she'll", "we'll"].contains(candidateLower)
      && iWillModernFollowers.contains(next.lowercased())
      && !model.hasPair(literalLower, next.lowercased())
  }

  /// Token-normalized retroactive (`t-1` once `next` is known) cost with boundary safety gates.
  private func retroactiveContextCost(
    candidate: String,
    literalLower: String,
    isLiteral: Bool,
    sameLetters: Bool,
    isModernWill: Bool = false,
    previous: String?,
    next: String,
    startsSentence: Bool,
    startsQuestionLead: Bool = false,
    endsStatement: Bool = false,
    model: TypingDecoderModel
  ) -> Double? {
    let cl = candidate.lowercased()
    if !isLiteral {
      if cl == "i'd", !Self.wouldOrHadFollowers.contains(next) { return nil }
      if cl == "she'll",
        !Self.sheWillFollowers.contains(next), !Self.iWillModernFollowers.contains(next)
      {
        return nil
      }
      // The model has few pairs for "will", so a missing one says nothing: "I'll" goes back to
      // "ill" only where the model knows "ill" before the next word.
      if literalLower == "i'll", cl == "ill", !model.hasPair(cl, next),
        !Self.illNounFollowers.contains(next)
      {
        return nil
      }
    }
    guard let expanded = Self.contractionWords[cl] else {
      let cost =
        Self.calibratedPairCost(of: cl, after: previous, model: model)
        + Self.calibratedPairCost(of: next, after: cl, model: model)
      if !isLiteral, !sameLetters {
        let hasBoundary =
          model.hasPair(cl, next) || (previous.map { model.hasPair($0, cl) } ?? false)
        guard hasBoundary else { return nil }
      }
      return cost
    }
    if !isLiteral {
      if let previous, Self.leftContractionBlockers.contains(previous) { return nil }
      if literalLower == "wed", cl == "we'd", let previous, model.hasPair(previous, "wed") {
        return nil
      }
      let exemptStatementAdjective =
        endsStatement && (startsSentence || startsQuestionLead)
        && Self.wereQuestionAdjectives.contains(next)
      if literalLower == "were", cl == "we're",
        startsSentence || startsQuestionLead || previous.map(Self.questionWords.contains) == true,
        Self.wereQuestionFollowers.contains(next), !exemptStatementAdjective
      {
        return nil
      }
      if literalLower == "well", cl == "we'll", startsSentence,
        Self.wellDiscourseFollowers.contains(next)
      {
        return nil
      }
    }
    var best = Double.infinity
    var matchedAny = false
    for words in expanded where words.count == 2 {
      let u1 = words[0]
      let u2 = words[1]
      let isModernWillForWord = !isLiteral && isModernWill && u2 == "will"
      let isModernIWould =
        !isLiteral && cl == "i'd" && Self.wouldOrHadFollowers.contains(next)
      if !isLiteral {
        if literalLower == "wed", cl == "we'd", u2 == "had", next == "to" { continue }
        if u2 != "is", u2 != "has", Self.invertedSubjects.contains(next) { continue }
        let leftOK =
          startsSentence
          || (previous.map {
            model.hasPair($0, u1)
              || (["i", "we", "he", "she"].contains(u1) && Self.chatClauseOpeners.contains($0))
              || (isModernWillForWord && Self.letsLeadConjunctions.contains($0))
          } ?? false)
        let rightOK =
          model.hasPair(u2, next) || isModernWillForWord || isModernIWould
          || (!Self.contextRichFollowers.contains(u2)
            && Self.calibratedPairCost(of: next, after: u2, model: model)
              < Self.calibratedPairCost(of: next, after: literalLower, model: model))
        guard leftOK && rightOK else { continue }
        if (literalLower == "well" || literalLower == "hell") && !isModernWillForWord {
          let rightGain =
            Self.calibratedPairCost(of: next, after: literalLower, model: model)
            - Self.calibratedPairCost(of: next, after: u2, model: model)
          guard rightGain >= 1.35 else { continue }
        }
      }
      var cost =
        Self.calibratedPairCost(of: u1, after: previous, model: model)
        + Self.calibratedPairCost(of: next, after: u2, model: model)
      if isLiteral || !sameLetters {
        cost += Self.calibratedPairCost(of: u2, after: u1, model: model)
      }
      if Self.contextRichFollowers.contains(u2), !model.hasPair(u2, next),
        !isModernWillForWord, !isModernIWould
      {
        cost += Self.contextMissingFollower
      }
      if startsSentence {
        cost -= Self.contextSentenceStart
      }
      if cost < best {
        best = cost
        matchedAny = true
      }
    }
    return matchedAny ? best : nil
  }

  /// The word of `word`'s group (`contextGroups`) that the words around it make clearly
  /// likelier, cased as `word` is, or nil to keep it. Never a word you kept or one of yours.
  func contextChoice(
    for word: String, previous: String?, next: String?, startsSentence: Bool = false,
    startsQuestionLead: Bool = false, endsStatement: Bool = false
  ) -> String? {
    guard let model = contextModel ?? decoder?.model,
      let group = Self.contextGroupOf[word.lowercased()]
    else { return nil }
    let lower = word.lowercased()
    guard !isKeptOrYours(word) else { return nil }

    if let next {
      var bestChoice: (word: String, gain: Double)?
      for other in group where other.lowercased() != lower {
        let sameLetters =
          other.replacingOccurrences(of: "'", with: "").lowercased()
          == lower.replacingOccurrences(of: "'", with: "")
        let isModernWill = Self.isModernWillCandidate(
          literalLower: lower, candidateLower: other.lowercased(), next: next, model: model)
        guard
          let own = retroactiveContextCost(
            candidate: word, literalLower: lower, isLiteral: true, sameLetters: sameLetters,
            previous: previous, next: next, startsSentence: startsSentence,
            startsQuestionLead: startsQuestionLead, endsStatement: endsStatement, model: model
          ),
          let cand = retroactiveContextCost(
            candidate: other, literalLower: lower, isLiteral: false, sameLetters: sameLetters,
            isModernWill: isModernWill, previous: previous, next: next,
            startsSentence: startsSentence, startsQuestionLead: startsQuestionLead,
            endsStatement: endsStatement, model: model
          )
        else { continue }
        let gain = own - cand
        let undoingContraction =
          sameLetters && Self.contractionWords[lower] != nil
          && Self.contractionWords[other.lowercased()] == nil
        let margin =
          undoingContraction
          ? 1.5
          : (isModernWill
            ? 0.0
            : (sameLetters ? Self.contextMargin.retroactive : Self.contextLetterMargin.retroactive))
        if gain >= margin, gain > (bestChoice?.gain ?? -.infinity) {
          bestChoice = (other, gain)
        }
      }
      guard let bestChoice else { return nil }
      return Self.matchContextCase(of: word, onto: bestChoice.word)
    }

    // Ambiguous words wait for the next word when nothing precedes them ("Were you…",
    // "Well done", "Hell no", "Wed morning"), and require an attested left pair mid-sentence.
    if ["were", "well", "hell", "wed"].contains(lower), previous == nil { return nil }
    // "shell" is a thing until a verb follows it.
    guard lower != "were", lower != "shell" else { return nil }
    if lower == "wed", let previous, model.hasPair(previous, "wed") { return nil }
    if let previous, Self.leftContractionBlockers.contains(previous),
      Self.contractionWords[lower] == nil
    {
      return nil
    }
    let own = forwardContextCost(
      word, previous: previous, startsSentence: startsSentence, model: model)
    var best: (word: String, cost: Double)?
    for other in group where other.lowercased() != lower {
      if let expanded = Self.contractionWords[other.lowercased()], let previous {
        guard expanded.contains(where: { model.hasPair(previous, $0[0]) }) else { continue }
      }
      let cost = forwardContextCost(
        other, previous: previous, startsSentence: startsSentence, model: model)
      if cost < best?.cost ?? .infinity { best = (other, cost) }
    }
    guard let best else { return nil }
    let sameLetters =
      best.word.replacingOccurrences(of: "'", with: "").lowercased()
      == lower.replacingOccurrences(of: "'", with: "")
    let margin = sameLetters ? Self.contextMargin.previous : Self.contextLetterMargin.previous
    guard own - best.cost >= margin else { return nil }
    return Self.matchContextCase(of: word, onto: best.word)
  }

  /// A word you kept after a correction, or one of yours.
  private func isKeptOrYours(_ word: String) -> Bool {
    let lower = word.lowercased()
    return suppressedInSession.contains(lower)
      || lexiconTerms.contains { $0.lowercased() == lower } || vocabularyTerm(for: word) != nil
  }

  /// `target` cased as `word` reads: a capital first letter carries over (a sentence's
  /// start), except the "I" of "I'd" or "I'll", which comes off ("I'd" to "id").
  private static func matchContextCase(of word: String, onto target: String) -> String {
    let startsWithI = word.hasPrefix("I'") && word.dropFirst(2).allSatisfy(\.isLowercase)
    guard let first = word.first, first.isUppercase, !startsWithI, let t = target.first else {
      return target
    }
    return t.uppercased() + target.dropFirst()
  }

  /// What stands before a finished word, for the grammar rules.
  private struct Surroundings {
    var previous: String?
    var earlier: String?
    var startsSentence: Bool
    var inFirstClause: Bool
    /// The word before, when only `leadWords` stand between the sentence's start and the word.
    var lead: String?
  }

  private static func surroundings(of word: String, before: String) -> Surroundings {
    let previous = previousWord(before, token: word)
    let upToPrevious = String(before.dropLast(word.count + 1))
    let previousAsTyped = String(upToPrevious.suffix(previous?.count ?? 0))
    let earlier = previousWord(upToPrevious, token: previousAsTyped)
    let upToEarlier = String(upToPrevious.dropLast(previousAsTyped.count + 1))
    let inFirstClause =
      startsSentence(before: upToPrevious, token: previousAsTyped)
      || earlier.map {
        startsSentence(before: upToEarlier, token: String(upToEarlier.suffix($0.count)))
      } == true
    return Surroundings(
      previous: previous, earlier: earlier,
      startsSentence: startsSentence(before: before, token: word), inFirstClause: inFirstClause,
      lead: leadWord(before: String(before.dropLast(word.count))))
  }

  /// The last word of `text` when it and every word before it in the sentence are in `allowed`.
  private static func leadWord(before text: String, allowed: Set<String> = leadWords) -> String? {
    var rest = Substring(text)
    var lead: String?
    while true {
      while rest.last == " " { rest = rest.dropLast() }
      var end = rest
      if end.last == "," { end = end.dropLast() }
      let word = String(end.reversed().prefix { $0.isLetter }.reversed())
      guard !word.isEmpty, allowed.contains(word.lowercased()) else { break }
      lead = lead ?? word.lowercased()
      rest = end.dropLast(word.count)
    }
    let atStart = AutoCapitalization.shouldCapitalize(
      mode: .sentences, before: String(rest), hasText: true)
    return atStart ? lead : nil
  }

  /// `word` as `choice` if it may change at all, cased as it was.
  private func mayRevise(_ word: String, to choice: String, after previous: String?) -> String? {
    guard !isKeptOrYours(word) else { return nil }
    let cased = Self.matchContextCase(of: word, onto: choice)
    return mayOffer(cased, after: previous) ? cased : nil
  }

  /// Whether `word` may be revised at all.
  private static func mayBeRevised(
    _ word: String, field: KeyboardFieldKind, autocorrectionType: UITextAutocorrectionType?
  ) -> Bool {
    guard field.takesWords, autocorrectionType != .no, word.count >= 2 else { return false }
    return word != word.uppercased() || word == word.lowercased() || word.hasPrefix("I'")
  }

  /// The word before the one being finished, revised now that `next` follows it: "well
  /// see" becomes "we'll see", as Apple's keyboard decides at the next word. `before` is
  /// the text up to the end of `word`; `beforeMark` says punctuation closed `next`, and
  /// `endsStatement` says `.` or `!` closed it. Nil to leave it.
  func revision(
    of word: String, before: String, next: String, beforeMark: Bool = false,
    endsStatement: Bool = false, field: KeyboardFieldKind,
    autocorrectionType: UITextAutocorrectionType?
  ) -> String? {
    guard Self.mayBeRevised(word, field: field, autocorrectionType: autocorrectionType),
      let nextWord = next.split(separator: " ").first.map({ String($0).lowercased() })
    else { return nil }
    let around = Self.surroundings(of: word, before: before)
    let lower = word.lowercased()
    let clauseLead =
      lower == "lets"
      ? Self.leadWord(
        before: String(before.dropLast(word.count)),
        allowed: Self.leadWords.union(Self.chatClauseOpeners).union(Self.letsLeadConjunctions))
      : around.lead
    let byGrammar: String? =
      switch lower {
      case "its":
        Self.itsIsItIs(
          earlier: around.earlier, previous: around.previous, next: nextWord,
          beforeMark: beforeMark,
          // "its" is never a subject, so a thinking verb anywhere opens its clause.
          opensClause: Self.opensClause(
            earlier: around.earlier, previous: around.previous, inFirstClause: true))
          ? "it's" : nil
      // Put in at the space, and the next word shows the bare one was meant.
      case "let's": Self.letsObjects.contains(nextWord) ? "lets" : nil
      case "i'd": Self.idNounFollowers.contains(nextWord) ? "id" : nil
      default:
        Self.clauseContraction(
          for: lower, earlier: around.earlier, previous: around.previous, next: nextWord,
          startsSentence: around.startsSentence, inFirstClause: around.inFirstClause,
          lead: clauseLead)
      }
    if let byGrammar, let revised = mayRevise(word, to: byGrammar, after: around.previous) {
      return revised
    }
    let isStanceLead = around.earlier == nil && ["sorry", "maybe"].contains(around.previous ?? "")
    let startsQuestionLead =
      isStanceLead
      || (around.lead != nil && around.lead == around.previous
        && ["so", "and", "but"].contains(around.previous ?? ""))
    guard
      let choice = contextChoice(
        for: word, previous: around.previous, next: nextWord,
        startsSentence: around.startsSentence, startsQuestionLead: startsQuestionLead,
        endsStatement: endsStatement),
      mayOffer(choice, after: around.previous)
    else { return nil }
    return choice
  }

  /// The word two back, revised now that `middle` and then `next` follow it: "were all set"
  /// becomes "we're all set". `before` is the text up to the end of `word`. Nil to leave it.
  func revision(
    of word: String, before: String, middle: String, next: String, field: KeyboardFieldKind,
    autocorrectionType: UITextAutocorrectionType?
  ) -> String? {
    let lower = word.lowercased()
    guard ["its", "were", "well"].contains(lower),
      Self.mayBeRevised(word, field: field, autocorrectionType: autocorrectionType),
      let third = next.split(separator: " ").first.map({ String($0).lowercased() })
    else { return nil }
    let around = Self.surroundings(of: word, before: before)
    let second = middle.lowercased()
    let choice: String?
    if lower == "its" {
      choice =
        Self.itsIsItIs(previous: around.previous, middle: second, third: third) ? "it's" : nil
    } else {
      let startsClause =
        around.startsSentence || around.lead != nil
        || Self.opensClause(
          earlier: around.earlier, previous: around.previous,
          inFirstClause: around.inFirstClause)
      choice =
        startsClause ? Self.clauseContraction(for: lower, middle: second, third: third) : nil
    }
    return choice.flatMap { mayRevise(word, to: $0, after: around.previous) }
  }
}
