import CoreGraphics
import Foundation
import UIKit

/// Retroactive word `t-1` context repair: caches a compact spatial candidate snapshot when word
/// `t-1` commits on Space, evaluates trigram + spatial noisy-channel gain once word `t` commits,
/// enforces strict `UITextDocumentProxy` pre-flight safety gates before touching the host field,
/// and provides 1-tap Backspace and strip-pill undo with session suppression.
enum RetroactiveWordRepair {
  struct Candidate: Equatable, Sendable {
    enum Kind: UInt8, Equatable, Sendable {
      case substitution
      case transposition
      case omission
    }

    var wordIndex: Int32
    var word: String
    var deltaTouch: Double
    var kind: Kind
  }

  struct UndoUnit: Equatable {
    var wrong: String
    var right: String
    var next: String
    var restoredPlain: String
    var correctedPlain: String
    var ending: String
    var renderedCorrectedFull: String
    var renderedRestoredFull: String
    var prefixPlain: String
    var expectedBefore: String
    var restoredExpectedBefore: String
    var charBeforeSpan: Character?
    var after: String?
    var document: UUID?
    var holdsSpace: Bool
  }

  struct SuppressedPair: Equatable {
    var wrong: String
    var right: String
  }

  struct State {
    static let maxSuppressed = 16
    static let maxAgeSeconds: TimeInterval = 5.0
    static let maxSpanUTF16 = 24
    static let maxCandidates = 6

    var selectionEpoch: UInt64 = 0
    var liveUndo: UndoUnit?
    var reapplyUnit: UndoUnit?
    private(set) var suppressed: [SuppressedPair] = []

    mutating func clearTransient() {
      liveUndo = nil
      reapplyUnit = nil
    }

    mutating func resetForField() {
      clearTransient()
      selectionEpoch &+= 1
    }

    mutating func cursorMoved() {
      clearTransient()
      selectionEpoch &+= 1
    }

    mutating func suppress(wrong: String, right: String) {
      let pair = SuppressedPair(wrong: wrong.lowercased(), right: right.lowercased())
      suppressed.removeAll { $0 == pair }
      suppressed.append(pair)
      while suppressed.count > Self.maxSuppressed {
        suppressed.removeFirst()
      }
    }

    mutating func unsuppress(wrong: String, right: String) {
      let pair = SuppressedPair(wrong: wrong.lowercased(), right: right.lowercased())
      suppressed.removeAll { $0 == pair }
    }

    func isSuppressed(wrong: String, right: String? = nil) -> Bool {
      let w = wrong.lowercased()
      guard let right else {
        return suppressed.contains { $0.wrong == w }
      }
      let r = right.lowercased()
      return suppressed.contains { $0.wrong == w && $0.right == r }
    }
  }

  static let commonTLDs: Set<String> = [
    "com", "org", "net", "edu", "gov", "io", "co", "ai", "app", "dev", "ly", "me", "xyz",
  ]

  static func sharedASCIIPrefixLength(_ first: String, _ second: String, limit: Int) -> Int {
    guard limit > 0 else { return 0 }
    var count = 0
    var i1 = first.startIndex
    var i2 = second.startIndex
    while count < limit, i1 < first.endIndex, i2 < second.endIndex {
      let c1 = first[i1]
      let c2 = second[i2]
      guard c1 == c2, c1.isASCII, c1.isLetter else { break }
      count += 1
      i1 = first.index(after: i1)
      i2 = second.index(after: i2)
    }
    return count
  }

  /// Captures up to `State.maxCandidates` spatially plausible runner-up words strictly from
  /// `taps` (substitutions near key borders, adjacent transpositions, and single omissions).
  static func snapshotCandidates(
    typed: String,
    taps: [CGPoint]?,
    model: TypingDecoderModel?,
    keys: TypingDecoder.Keys?,
    parameters: TypingDecoder.Parameters,
    neverSuggest: TypingDecoder.NeverSuggest
  ) -> [Candidate] {
    let lower = typed.lowercased()
    let n = lower.count
    guard n >= 2, let taps, taps.count == n, let model, let keys,
      let litCodes = model.encode(lower),
      !litCodes.contains(where: { $0 == model.apostropheCode })
    else { return [] }

    guard
      let costs = TypingDecoder.tapCostMatrix(
        taps: taps, model: model, keys: keys, parameters: parameters
      )
    else { return [] }

    var litSpatial = 0.0
    for (i, code) in litCodes.enumerated() {
      let c = costs[i][Int(code)]
      guard c.isFinite else { return [] }
      litSpatial += c
    }
    let litIndex = model.index(ofCodes: litCodes)
    let apostrophe = Int(model.apostropheCode ?? 0)
    var found: [Int: (deltaTouch: Double, kind: Candidate.Kind)] = [:]

    // 1. Boundary-ambiguous substitutions (dead-center neighbor taps exceed 3.6 nats).
    let choices: [[(code: Int, cost: Double)]] = costs.map { row in
      row.enumerated()
        .filter { $0.offset > 0 && $0.offset != apostrophe && $0.element <= 4.5 }
        .sorted { $0.element < $1.element }
        .prefix(4)
        .map { ($0.offset, $0.element) }
    }

    func searchSubstitutions(depth: Int, lo: Int, hi: Int, spatial: Double) {
      if spatial - litSpatial > 3.6 { return }
      if depth == n {
        if model.length(lo) == n, lo != litIndex, !neverSuggest.words.contains(lo) {
          let delta = spatial - litSpatial
          if delta < (found[lo]?.deltaTouch ?? .infinity) {
            found[lo] = (delta, .substitution)
          }
        }
        return
      }
      for choice in choices[depth] {
        let (nlo, nhi) = model.narrow(lo, hi, depth: depth, byte: choice.code)
        if nlo < nhi {
          searchSubstitutions(depth: depth + 1, lo: nlo, hi: nhi, spatial: spatial + choice.cost)
        }
      }
    }
    searchSubstitutions(depth: 0, lo: 0, hi: model.wordCount, spatial: 0)

    // 2. Adjacent letter transpositions (4+ letters: "form" -> "from", "untied" -> "united").
    if n >= 4 {
      for swapAt in 0..<(n - 1) where litCodes[swapAt] != litCodes[swapAt + 1] {
        var lo = 0
        var hi = model.wordCount
        var spatial = 0.0
        var valid = true
        for d in 0..<n {
          let srcTap = d == swapAt ? swapAt + 1 : (d == swapAt + 1 ? swapAt : d)
          let code =
            d == swapAt ? litCodes[swapAt + 1] : (d == swapAt + 1 ? litCodes[swapAt] : litCodes[d])
          (lo, hi) = model.narrow(lo, hi, depth: d, byte: Int(code))
          if lo >= hi {
            valid = false
            break
          }
          spatial += costs[srcTap][Int(code)]
        }
        if valid, model.length(lo) == n, lo != litIndex, !neverSuggest.words.contains(lo) {
          let delta = (spatial - litSpatial) + 3.5
          if delta < (found[lo]?.deltaTouch ?? .infinity) {
            found[lo] = (delta, .transposition)
          }
        }
      }
    }

    // 3. Single omitted interior/trailing letter on 5+ letter words ("manger" -> "manager").
    if n >= 5, litSpatial <= 4.0 {
      for insAt in 1...n {
        var lo = 0
        var hi = model.wordCount
        var prefixOK = true
        for d in 0..<insAt {
          (lo, hi) = model.narrow(lo, hi, depth: d, byte: Int(litCodes[d]))
          if lo >= hi {
            prefixOK = false
            break
          }
        }
        guard prefixOK else { continue }
        for extraCode in 1..<model.characters.count where extraCode != apostrophe {
          var (lo2, hi2) = model.narrow(lo, hi, depth: insAt, byte: extraCode)
          guard lo2 < hi2 else { continue }
          var suffixOK = true
          for d in insAt..<n {
            (lo2, hi2) = model.narrow(lo2, hi2, depth: d + 1, byte: Int(litCodes[d]))
            if lo2 >= hi2 {
              suffixOK = false
              break
            }
          }
          if suffixOK, model.length(lo2) == n + 1, lo2 != litIndex,
            !neverSuggest.words.contains(lo2)
          {
            let delta = 6.5
            if delta < (found[lo2]?.deltaTouch ?? .infinity) {
              found[lo2] = (delta, .omission)
            }
          }
        }
      }
    }

    return
      found
      .map {
        Candidate(
          wordIndex: Int32($0.key), word: model.word($0.key), deltaTouch: $0.value.deltaTouch,
          kind: $0.value.kind)
      }
      .sorted { $0.deltaTouch < $1.deltaTouch }
      .prefix(State.maxCandidates)
      .map { $0 }
  }

  private static func calibratedLM(
    of word: String, after previous: String?, model: TypingDecoderModel
  ) -> Double {
    model.calibratedPairCost(of: word, after: previous)
  }

  static func chooseCandidate(
    from candidates: [Candidate],
    literal: String,
    previous: String?,
    next: String,
    model: TypingDecoderModel,
    lmWeight: Double,
    neverSuggest: TypingDecoder.NeverSuggest
  ) -> String? {
    guard !candidates.isEmpty else { return nil }
    let litLower = literal.lowercased()
    guard let nextLower = next.lowercased().split(separator: " ").first.map(String.init),
      !nextLower.isEmpty
    else {
      return nil
    }
    let prevIdx = previous.flatMap { model.index(of: $0) }
    let nextIdx = model.index(of: nextLower)
    let clLit = calibratedLM(of: litLower, after: previous, model: model)
    let crLit = calibratedLM(of: nextLower, after: litLower, model: model)
    let hasLeftLit = previous.map { model.hasPair($0, litLower) } ?? false
    let hasRightLit = model.hasPair(litLower, nextLower)

    var best: (word: String, netScore: Double)?
    for cand in candidates {
      let candIdx = Int(cand.wordIndex)
      guard model.hasPair(cand.word, nextLower),
        !neverSuggest.follows(candIdx, after: prevIdx),
        !(nextIdx.map { neverSuggest.follows($0, after: candIdx) } ?? false)
      else { continue }
      if let previous, hasLeftLit, !model.hasPair(previous, cand.word) { continue }
      let clCand = calibratedLM(of: cand.word, after: previous, model: model)
      let crCand = calibratedLM(of: nextLower, after: cand.word, model: model)
      let leftGain = clLit - clCand
      let rightGain = crLit - crCand
      let totalLM = leftGain + rightGain
      let strongRight = rightGain >= 1.5 || (!hasRightLit && rightGain >= 1.0 && totalLM >= 5.5)
      guard strongRight, leftGain >= -0.25 else { continue }

      let netScore = lmWeight * totalLM - cand.deltaTouch
      let passes: Bool =
        switch cand.kind {
        case .substitution:
          totalLM >= 4.5 && netScore >= 5.5
        case .transposition:
          totalLM >= 4.2 && netScore >= 2.75
            && (!hasRightLit || previous != nil || rightGain >= 1.9)
        case .omission:
          totalLM >= 9.0 && netScore >= 6.5
        }
      if passes, netScore > (best?.netScore ?? -.infinity) {
        best = (cand.word, netScore)
      }
    }
    return best?.word
  }
}

@MainActor
extension TypingEngine {
  struct FinishedWord {
    var text: String
    var typed: String
    var before: String
    var rawBefore: String
    var rawWord: String
    var previous: String?
    var startsSentence: Bool
    var after: String?
    var document: UUID?
    var selectionEpoch: UInt64
    var at: TimeInterval
    var taps: [CGPoint]?
    var space: CGPoint?
    /// The word's own keys and the space after it, kept when autocorrect changed its length too.
    /// Nil when it was split ("ofthe") or joined, so the keys aren't this one word's.
    var tapped: TappedWord?
    var candidates: [RetroactiveWordRepair.Candidate]
    /// The word committed just before this one, while the text still reads as the two were typed.
    var earlier: EarlierWord?
    /// True when the keyboard produced this word (every letter tapped, or swiped), rather
    /// than found already in the field; only those may change from two words on.
    var isKeyboardWord = false

    /// This word as the one before the next, when the keyboard typed every letter of it (or
    /// swiped it): a word you found in the field is never changed from two words on.
    var asEarlier: EarlierWord? {
      guard isKeyboardWord || taps?.count == typed.count else { return nil }
      return EarlierWord(
        text: text, typed: typed, rawWord: rawWord, before: before,
        startsSentence: startsSentence, document: document, selectionEpoch: selectionEpoch, at: at)
    }
  }

  /// A word two back from the one being typed, which that one may still settle ("were all set").
  struct EarlierWord {
    var text: String
    var typed: String
    var rawWord: String
    var before: String
    var startsSentence: Bool
    var document: UUID?
    var selectionEpoch: UInt64
    var at: TimeInterval
  }

  struct TappedWord {
    var typed: String
    var taps: [CGPoint]
    var space: CGPoint
  }

  /// `point` is where the space was tapped, `before` the text up to and with what it typed (the
  /// period and its space, or a second space), `previous` the word it went in after.
  struct PeriodSpace {
    var point: CGPoint
    var before: String
    var previous: String?
    var at: TimeInterval
    var document: UUID?
  }

  /// `prefix` is the text before the word as it was typed. `previousWord` is the finished word
  /// before this one, kept only if the text is still the two of them in a row.
  func rememberFinishedWord(
    typed: String?, taps: [CGPoint]?, space: CGPoint?, after prefix: Substring?,
    following previousWord: EarlierWord? = nil
  ) {
    guard let typed, let before = typingContext, before.last == " ",
      let word = AutocorrectEngine.wordAtCursor(in: String(before.dropLast()))
    else {
      finishedWord = nil
      return
    }
    let rawReported = target.documentContextBeforeInput
    let rawBefore: String
    let rawWord: String
    if let rawReported, !isHostLagging, rawReported.last == " ",
      rawReported.count >= word.count + 1
    {
      let trimmed = rawReported.dropLast()
      rawBefore = rawReported
      rawWord = String(trimmed.suffix(word.count))
    } else {
      let prefixChar = before.dropLast(word.count + 1).last
      let curled = smartened(word, after: .some(prefixChar))
      rawWord = curled
      rawBefore = String(before.dropLast(word.count + 1)) + curled + " "
    }

    let beforeWord = String(before.dropLast())
    let previous = AutocorrectEngine.previousWord(beforeWord, token: word)
    let startsSentence = AutocorrectEngine.startsSentence(before: beforeWord, token: word)
    let now = clock()
    let doc = target.documentIdentifier
    let after = target.documentContextAfterInput
    let epoch = retroactiveRepair.selectionEpoch
    let earlier = earlierWord(
      following: previousWord, before: before, rawBefore: rawBefore, word: word, rawWord: rawWord,
      document: doc, selectionEpoch: epoch, now: now)

    var tapped: TappedWord?
    if let taps, let space, before.dropLast(word.count + 1) == prefix {
      tapped = TappedWord(typed: typed, taps: taps, space: space)
    }

    guard word.filter({ $0 != "'" }).count == typed.count else {
      finishedWord = FinishedWord(
        text: word, typed: word, before: before, rawBefore: rawBefore, rawWord: rawWord,
        previous: previous, startsSentence: startsSentence, after: after, document: doc,
        selectionEpoch: epoch, at: now, taps: nil, space: nil, tapped: tapped, candidates: [],
        earlier: earlier, isKeyboardWord: taps?.count == word.count
      )
      return
    }

    var candidates: [RetroactiveWordRepair.Candidate] = []
    if word.caseInsensitiveCompare(typed) == .orderedSame, !typed.contains("'"),
      field == .text, target.autocorrectionType != .no
    {
      let model = autocorrect.decoder?.model ?? autocorrect.contextModel ?? letterOdds
      if let model {
        let keys = autocorrect.decoderKeys ?? TypingDecoder.Keys(layout: layout)
        let params =
          autocorrect.decoder?.parameters ?? TypingDecoder.Parameters()
        let never = autocorrect.decoder?.neverSuggest ?? TypingDecoder.NeverSuggest()
        candidates = RetroactiveWordRepair.snapshotCandidates(
          typed: typed, taps: taps, model: model, keys: keys,
          parameters: params, neverSuggest: never
        )
      }
    }

    finishedWord = FinishedWord(
      text: word, typed: typed, before: before, rawBefore: rawBefore, rawWord: rawWord,
      previous: previous, startsSentence: startsSentence, after: after, document: doc,
      selectionEpoch: epoch, at: now, taps: taps, space: space, tapped: tapped,
      candidates: candidates, earlier: earlier, isKeyboardWord: taps?.count == typed.count
    )
  }

  /// Remembers a swiped word so the next swiped or tapped word can still revise it (or two
  /// back) via `AutocorrectEngine.revision`, with its pending space modeled in `before`.
  func rememberSwipedFinishedWord(
    word: String, before afterInsert: String, following previousWord: EarlierWord? = nil
  ) {
    guard afterInsert.hasSuffix(word) else {
      finishedWord = nil
      return
    }
    let beforeWithSpace = afterInsert + " "
    let (rawWord, rawBeforeWithSpace) = rawWordAndBeforeWithSpace(
      for: word, in: afterInsert)
    let previous = AutocorrectEngine.previousWord(afterInsert, token: word)
    let startsSentence = AutocorrectEngine.startsSentence(before: afterInsert, token: word)
    let now = clock()
    let doc = target.documentIdentifier
    let after = target.documentContextAfterInput
    let epoch = retroactiveRepair.selectionEpoch
    let earlier = earlierWord(
      following: previousWord, before: beforeWithSpace, rawBefore: rawBeforeWithSpace,
      word: word, rawWord: rawWord, document: doc, selectionEpoch: epoch, now: now)
    // Swipe paths cannot type an apostrophe directly, so apostrophes in the top swipe reading
    // remain revisable when the next word settles grammar ("let's me" -> "lets me").
    let typed = word.filter { $0 != "'" && $0 != "\u{2019}" }
    finishedWord = FinishedWord(
      text: word, typed: typed, before: beforeWithSpace, rawBefore: rawBeforeWithSpace,
      rawWord: rawWord, previous: previous, startsSentence: startsSentence, after: after,
      document: doc, selectionEpoch: epoch, at: now, taps: nil, space: nil, tapped: nil,
      candidates: [], earlier: earlier, isKeyboardWord: true
    )
  }

  /// Remembers a tapped word when the user immediately swipes the next word instead of tapping
  /// space first ("its" -> tap "a" -> swipe "shame").
  func rememberTappedWordBeforeSwipe(
    token: String, taps: [CGPoint], before: String, following previousWord: EarlierWord? = nil
  ) {
    guard taps.count == token.count, before.hasSuffix(token) else { return }
    let beforeWithSpace = before + " "
    let (rawWord, rawBeforeWithSpace) = rawWordAndBeforeWithSpace(for: token, in: before)
    let previous = AutocorrectEngine.previousWord(before, token: token)
    let startsSentence = AutocorrectEngine.startsSentence(before: before, token: token)
    let now = clock()
    let doc = target.documentIdentifier
    let after = target.documentContextAfterInput
    let epoch = retroactiveRepair.selectionEpoch
    let earlier = earlierWord(
      following: previousWord, before: beforeWithSpace, rawBefore: rawBeforeWithSpace,
      word: token, rawWord: rawWord, document: doc, selectionEpoch: epoch, now: now)
    finishedWord = FinishedWord(
      text: token, typed: token, before: beforeWithSpace, rawBefore: rawBeforeWithSpace,
      rawWord: rawWord, previous: previous, startsSentence: startsSentence, after: after,
      document: doc, selectionEpoch: epoch, at: now, taps: taps, space: nil, tapped: nil,
      candidates: [], earlier: earlier, isKeyboardWord: true
    )
  }

  private func rawWordAndBeforeWithSpace(for word: String, in before: String) -> (String, String) {
    if let rawReported = target.documentContextBeforeInput, !isHostLagging,
      rawReported.count >= word.count,
      SmartPunctuation.plain(String(rawReported.suffix(word.count))) == word
    {
      return (String(rawReported.suffix(word.count)), rawReported + " ")
    }
    let prefix = before.dropLast(word.count)
    let curled = smartened(word, after: .some(prefix.last))
    return (curled, String(prefix) + curled + " ")
  }

  private func earlierWord(
    following previousWord: EarlierWord?,
    before: String,
    rawBefore: String,
    word: String,
    rawWord: String,
    document: UUID?,
    selectionEpoch: UInt64,
    now: TimeInterval
  ) -> EarlierWord? {
    previousWord.flatMap { earlier in
      let elapsed = now - earlier.at
      return earlier.document == document && earlier.selectionEpoch == selectionEpoch
        && elapsed >= 0 && elapsed <= RetroactiveWordRepair.State.maxAgeSeconds
        && before == earlier.before + word + " "
        && rawBefore.hasSuffix(earlier.rawWord + " " + rawWord + " ") ? earlier : nil
    }
  }

  private func isProtectedFromRetroactive(
    _ word: String, typed: String, startsSentence: Bool
  ) -> Bool {
    let lower = word.lowercased()
    if typed.contains("'") || typed.contains("\u{2019}") { return true }
    if retroactiveRepair.isSuppressed(wrong: lower) { return true }
    if autocorrect.suppressedInSession.contains(lower)
      || AutocorrectEngine.shorthandAllowlist.contains(lower)
    {
      return true
    }
    if autocorrect.lexiconTerms.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame })
      || autocorrect.vocabularyTerm(for: word) != nil
      || autocorrect.isVocabularySpelling(word)
    {
      return true
    }
    // ALL-CAPS, camelCase, or mid-sentence capitalized proper nouns stay untouched.
    if word.dropFirst().contains(where: \.isUppercase) { return true }
    if word.first?.isUppercase == true, !startsSentence, word.count > 1,
      word != "I", !word.hasPrefix("I'"), !word.hasPrefix("I\u{2019}")
    {
      return true
    }
    return false
  }

  /// The checks before touching the field: plain prose, nothing selected, the same place and
  /// document within five seconds, a word that may change, and text that reads exactly as
  /// expected with a safe character before it. With `earlier`, the word to change is that one,
  /// two back, and the text rewritten runs from it.
  func canRewriteFinishedWord(
    _ finished: FinishedWord,
    changing earlier: EarlierWord? = nil,
    plainToken: String,
    ending: String,
    before: String
  ) -> (rawBefore: String, oldRawSpan: String, charBeforeSpan: Character?)? {
    // 1. Strict prose field & keyboard trait gate (excludes URL, email, Safari webSearch and
    // fields typed literally).
    guard field == .text,
      target.textContentType != .nickname,
      target.autocorrectionType != .no,
      ending.isEmpty || ending == " "
        || (ending.count == 1 && SmartPunctuation.clauseClosing.contains(ending.first!))
    else {
      return nil
    }
    if let kt = target.keyboardType,
      [
        .URL, .emailAddress, .webSearch, .asciiCapableNumberPad, .numberPad, .decimalPad,
        .numbersAndPunctuation,
      ].contains(kt)
    {
      return nil
    }
    if ending == ".", RetroactiveWordRepair.commonTLDs.contains(plainToken.lowercased()) {
      return nil
    }

    // 2. Nothing selected and the text after the cursor unchanged.
    guard !hasSelection,
      target.documentContextAfterInput == finished.after
    else {
      return nil
    }

    // 3. Same document & zero external cursor movement & 5-second staleness cap.
    let elapsed = clock() - finished.at
    guard target.documentIdentifier == finished.document,
      retroactiveRepair.selectionEpoch == finished.selectionEpoch,
      elapsed >= 0, elapsed <= RetroactiveWordRepair.State.maxAgeSeconds
    else {
      return nil
    }

    // 4. Explicit-intent & vocabulary/suppression lock.
    guard
      !isProtectedFromRetroactive(
        earlier?.text ?? finished.text, typed: earlier?.typed ?? finished.typed,
        startsSentence: earlier?.startsSentence ?? finished.startsSentence),
      before == finished.before + plainToken
    else {
      return nil
    }

    // 5. Live proxy non-nil, caught up, and exact UTF-8 + UTF-16 suffix match.
    guard let rawBefore = target.documentContextBeforeInput, !isHostLagging,
      rawBefore.count >= plainToken.count
    else {
      return nil
    }
    let rawToken = String(rawBefore.suffix(plainToken.count))
    guard SmartPunctuation.plain(rawToken) == plainToken else { return nil }
    let words = [earlier?.rawWord, finished.rawWord].compactMap { $0 }
    let oldRawSpan = words.joined(separator: " ") + " " + rawToken
    guard oldRawSpan.count == oldRawSpan.utf16.count,
      oldRawSpan.utf16.count <= RetroactiveWordRepair.State.maxSpanUTF16,
      !oldRawSpan.unicodeScalars.contains(where: {
        $0.value > 0xFFFF || $0.value == 0xFFFC || $0.properties.isEmojiPresentation
          || $0.properties.canonicalCombiningClass != .notReordered
      }),
      rawBefore.utf8.count >= oldRawSpan.utf8.count,
      rawBefore.utf8.suffix(oldRawSpan.utf8.count).elementsEqual(oldRawSpan.utf8),
      rawBefore.utf16.count >= oldRawSpan.utf16.count,
      rawBefore.utf16.suffix(oldRawSpan.utf16.count).elementsEqual(oldRawSpan.utf16)
    else {
      return nil
    }

    // Verify zero WebView drift in the context window preceding `w_{t-1}`.
    if finished.rawBefore.utf16.count <= 64 {
      let expectedFull = finished.rawBefore + rawToken
      guard rawBefore.utf16.elementsEqual(expectedFull.utf16) else { return nil }
    } else {
      let windowTail = String(finished.rawBefore.suffix(64)) + rawToken
      guard rawBefore.utf16.count >= windowTail.utf16.count,
        rawBefore.utf16.suffix(windowTail.utf16.count).elementsEqual(windowTail.utf16)
      else {
        return nil
      }
    }

    // 6. Safe left boundary before the word to change (protects @mentions, #channels, /paths, URLs,
    //    inline code backticks, NSAttachment pills, and adjacent multi-scalar emojis).
    let prefixBeforeSpan = rawBefore.dropLast(oldRawSpan.count)
    let charBeforeSpan = prefixBeforeSpan.last
    if let prevChar = charBeforeSpan {
      guard prevChar == " " || prevChar == "\n" || "([{\"'\u{201C}\u{2018}".contains(prevChar)
      else {
        return nil
      }
    }
    if prefixBeforeSpan.suffix(4).contains("\u{FFFC}") { return nil }
    if !prefixBeforeSpan.filter({ $0 == "`" }).count.isMultiple(of: 2) { return nil }

    return (rawBefore, oldRawSpan, charBeforeSpan)
  }

  /// A word before the cursor to put in place of another: what the revert offers, what goes in,
  /// and the field's text it takes the place of.
  struct Revision {
    var from: String
    var to: String
    /// The words between `from` and the one being finished, each with its space.
    var between = ""
    var rawBefore: String
    var oldRawSpan: String
    var charBeforeSpan: Character?
  }

  /// The word before `plainToken` revised now that `nextWord` follows it, else the word two
  /// back now that both do, or nil to leave them.
  func retroactiveRevision(
    of finished: FinishedWord,
    plainToken: String,
    nextWord: String,
    ending: String,
    before: String
  ) -> Revision? {
    previousWordRevision(
      of: finished, plainToken: plainToken, nextWord: nextWord, ending: ending, before: before)
      ?? twoBackRevision(
        of: finished, plainToken: plainToken, nextWord: nextWord, ending: ending, before: before)
  }

  /// The word two back, which needed both words after it ("were all set", "its time to").
  private func twoBackRevision(
    of finished: FinishedWord,
    plainToken: String,
    nextWord: String,
    ending: String,
    before: String
  ) -> Revision? {
    guard let earlier = finished.earlier,
      let fixed = autocorrect.revision(
        of: earlier.text, before: String(earlier.before.dropLast()), middle: finished.text,
        next: nextWord, field: field, autocorrectionType: target.autocorrectionType),
      fixed != earlier.text,
      let verified = canRewriteFinishedWord(
        finished, changing: earlier, plainToken: plainToken, ending: ending, before: before)
    else { return nil }
    return Revision(
      from: earlier.text, to: fixed, between: finished.text + " ", rawBefore: verified.rawBefore,
      oldRawSpan: verified.oldRawSpan, charBeforeSpan: verified.charBeforeSpan)
  }

  private func previousWordRevision(
    of finished: FinishedWord,
    plainToken: String,
    nextWord: String,
    ending: String,
    before: String
  ) -> Revision? {
    guard
      let verified = canRewriteFinishedWord(
        finished, plainToken: plainToken, ending: ending, before: before
      )
    else {
      return nil
    }
    func revision(to word: String) -> Revision {
      Revision(
        from: finished.text, to: word, rawBefore: verified.rawBefore,
        oldRawSpan: verified.oldRawSpan, charBeforeSpan: verified.charBeforeSpan
      )
    }

    let beforeFirstWord = String(finished.before.dropLast())
    if ending == " ",
      let pronoun = autocorrect.shiftedPronounRepair(
        finished.text, next: nextWord, taps: finished.taps,
        keys: autocorrect.decoderKeys
      )
    {
      return revision(to: pronoun)
    }
    if let contextFixed = autocorrect.revision(
      of: finished.text, before: beforeFirstWord, next: nextWord,
      beforeMark: ending.first.map(SmartPunctuation.clauseClosing.contains) ?? false,
      field: field, autocorrectionType: target.autocorrectionType
    ), contextFixed != finished.text,
      !retroactiveRepair.isSuppressed(wrong: finished.text, right: contextFixed)
    {
      return revision(to: contextFixed)
    }

    // Spatial / transposition runner-up candidates from `t-1`'s actual tap sequence.
    guard !finished.candidates.isEmpty,
      let model = autocorrect.decoder?.model ?? autocorrect.contextModel ?? letterOdds
    else {
      return nil
    }
    let lmWeight =
      (autocorrect.decoder?.parameters ?? TypingDecoder.Parameters())
      .lmWeight
    let never = autocorrect.decoder?.neverSuggest ?? TypingDecoder.NeverSuggest()
    guard
      let rawChoice = RetroactiveWordRepair.chooseCandidate(
        from: finished.candidates, literal: finished.text, previous: finished.previous,
        next: nextWord, model: model, lmWeight: lmWeight, neverSuggest: never
      ), autocorrect.mayOffer(rawChoice, after: finished.previous)
    else {
      return nil
    }
    let finalChoice = AutocorrectEngine.matchCase(of: finished.text, onto: rawChoice)
    guard finalChoice != finished.text,
      !retroactiveRepair.isSuppressed(wrong: finished.text, right: finalChoice)
    else {
      return nil
    }
    return revision(to: finalChoice)
  }

  var activeRetroactiveUndo: RetroactiveWordRepair.UndoUnit? {
    guard let unit = retroactiveRepair.liveUndo, isRetroactiveUndoIntact(unit) else { return nil }
    return unit
  }

  var activeRetroactiveReapply: RetroactiveWordRepair.UndoUnit? {
    guard let unit = retroactiveRepair.reapplyUnit, isRetroactiveReapplyIntact(unit) else {
      return nil
    }
    return unit
  }

  func isRetroactiveReapplySuggestion(_ suggestion: KeyboardSuggestion) -> Bool {
    guard suggestion.kind == .secondary, let unit = activeRetroactiveReapply else { return false }
    return suggestion.replacement == unit.correctedPlain
  }

  private func isRetroactiveUndoIntact(_ unit: RetroactiveWordRepair.UndoUnit) -> Bool {
    guard !hasSelection,
      target.documentContextAfterInput == unit.after,
      target.documentIdentifier == unit.document,
      unit.holdsSpace == spacePending,
      let rawBefore = target.documentContextBeforeInput, !isHostLagging
    else {
      return false
    }
    let expected = unit.renderedCorrectedFull
    return rawBefore.utf16.count >= expected.utf16.count
      && rawBefore.utf16.suffix(expected.utf16.count).elementsEqual(expected.utf16)
      && textBefore == unit.expectedBefore
  }

  private func isRetroactiveReapplyIntact(_ unit: RetroactiveWordRepair.UndoUnit) -> Bool {
    guard !hasSelection,
      target.documentContextAfterInput == unit.after,
      target.documentIdentifier == unit.document,
      unit.holdsSpace == spacePending,
      let rawBefore = target.documentContextBeforeInput, !isHostLagging
    else {
      return false
    }
    let expected = unit.renderedRestoredFull
    return rawBefore.utf16.count >= expected.utf16.count
      && rawBefore.utf16.suffix(expected.utf16.count).elementsEqual(expected.utf16)
      && textBefore == unit.restoredExpectedBefore
  }

  func commitRetroactiveRevision(
    _ revised: Revision,
    token: String,
    word: String,
    fix: (original: String, replacement: String)?,
    ending: String,
    before: String,
    holdsSpace: Bool? = nil
  ) {
    retroactiveRepair.clearTransient()
    let original = revised.from + " " + revised.between + (fix?.original ?? token)
    let correctedPlain = revised.to + " " + revised.between + word
    let restoredPlain = revised.from + " " + revised.between + word
    let prefixPlain = String(before.dropLast(original.count))
    let renderedCorrectedFull = smartened(
      correctedPlain + ending, after: .some(revised.charBeforeSpan))
    let renderedRestoredFull = smartened(
      restoredPlain + ending, after: .some(revised.charBeforeSpan))
    let shared = RetroactiveWordRepair.sharedASCIIPrefixLength(
      revised.oldRawSpan, renderedCorrectedFull, limit: min(revised.from.count, revised.to.count)
    )
    let deleteCount = revised.oldRawSpan.count - shared
    let insertSlice = String(renderedCorrectedFull.dropFirst(shared))

    rememberTypingContext(before: prefixPlain, inserted: renderedCorrectedFull)
    tokenTaps.removeAll()
    withOwnEdit {
      for _ in 0..<deleteCount { target.deleteBackward() }
      if let afterDel = target.documentContextBeforeInput, !isHostLagging,
        afterDel.utf16.count != revised.rawBefore.utf16.count - deleteCount
      {
        forgetTypingContext()
      }
      if !insertSlice.isEmpty { target.insertText(insertSlice) }
    }

    var changes: [AutocorrectEngine.AppliedCorrection.Change] = [
      .init(from: revised.from, to: revised.to, isRetroactiveRevision: true)
    ]
    if let fix { changes.append(.init(from: fix.original, to: word)) }
    recordCorrection(original: original, corrected: correctedPlain, changes: changes)
    retroactiveRepair.liveUndo = RetroactiveWordRepair.UndoUnit(
      wrong: revised.from, right: revised.to, next: word,
      restoredPlain: restoredPlain, correctedPlain: correctedPlain, ending: ending,
      renderedCorrectedFull: renderedCorrectedFull, renderedRestoredFull: renderedRestoredFull,
      prefixPlain: prefixPlain,
      expectedBefore: prefixPlain + SmartPunctuation.plain(renderedCorrectedFull),
      restoredExpectedBefore: prefixPlain + SmartPunctuation.plain(renderedRestoredFull),
      charBeforeSpan: revised.charBeforeSpan, after: target.documentContextAfterInput,
      document: target.documentIdentifier, holdsSpace: holdsSpace ?? ending.isEmpty
    )
  }

  private func replaceRetroactiveSpan(
    from oldFull: String, to newFull: String, prefixPlain: String, prefixCap: Int
  ) {
    let shared = RetroactiveWordRepair.sharedASCIIPrefixLength(oldFull, newFull, limit: prefixCap)
    rememberTypingContext(before: prefixPlain, inserted: newFull)
    let slice = String(newFull.dropFirst(shared))
    withOwnEdit {
      for _ in 0..<(oldFull.count - shared) { target.deleteBackward() }
      if !slice.isEmpty { target.insertText(slice) }
    }
  }

  /// 1-tap Backspace or strip-pill undo of the just-applied retroactive `t-1` repair.
  func undoRetroactiveRepairIfNeeded() -> Bool {
    guard let unit = activeRetroactiveUndo else { return false }
    retroactiveRepair.liveUndo = nil
    if unit.holdsSpace { suggestionSpaceBefore = nil }
    autocorrect.forgetCorrection()
    tokenTaps.removeAll()
    finishedWord = nil
    lastSpaceAt = nil
    replaceRetroactiveSpan(
      from: unit.renderedCorrectedFull, to: unit.renderedRestoredFull,
      prefixPlain: unit.prefixPlain, prefixCap: min(unit.right.count, unit.wrong.count)
    )
    retroactiveRepair.suppress(wrong: unit.wrong, right: unit.right)
    if var swiped = swipedWord, unit.ending.isEmpty {
      swiped.before = unit.restoredExpectedBefore
      swiped.after = target.documentContextAfterInput
      swipedWord = swiped
    }
    retroactiveRepair.reapplyUnit = unit
    didEdit()
    if unit.holdsSpace { holdSpaceAfterWord() }
    return true
  }

  func reapplyRetroactiveRepairIfNeeded(_ suggestion: KeyboardSuggestion) -> Bool {
    guard isRetroactiveReapplySuggestion(suggestion), let unit = activeRetroactiveReapply else {
      return false
    }
    retroactiveRepair.reapplyUnit = nil
    if unit.holdsSpace { suggestionSpaceBefore = nil }
    tokenTaps.removeAll()
    finishedWord = nil
    lastSpaceAt = nil
    replaceRetroactiveSpan(
      from: unit.renderedRestoredFull, to: unit.renderedCorrectedFull,
      prefixPlain: unit.prefixPlain, prefixCap: min(unit.wrong.count, unit.right.count)
    )
    retroactiveRepair.unsuppress(wrong: unit.wrong, right: unit.right)
    recordCorrection(
      original: unit.restoredPlain, corrected: unit.correctedPlain,
      changes: [.init(from: unit.wrong, to: unit.right, isRetroactiveRevision: true)]
    )
    if var swiped = swipedWord, unit.ending.isEmpty {
      swiped.before = unit.expectedBefore
      swiped.after = target.documentContextAfterInput
      swipedWord = swiped
    }
    retroactiveRepair.liveUndo = unit
    didEdit()
    if unit.holdsSpace { holdSpaceAfterWord() }
    return true
  }
}
