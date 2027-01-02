import Foundation

/// The file names already written around the cursor, so a spoken one is written as it appears
/// ("session store dot swift" becomes `SessionStore.swift`).
///
/// Pure text rules, no word embedding model: uses the memory-mapped `OrdinaryEnglishWords`
/// word list so the keyboard extension keeps its memory low. A name counts only when it was said
/// together with its ending, and only when one visible file fits clearly better than every other.
package struct NearbyFileNames: Sendable {
  struct File: Sendable, Equatable {
    let shown: String
    /// The words and numbers before the ending (empty for single-dot dotfiles like `.gitignore`).
    let stem: [String]
    let ending: String
    /// `stem` in one piece.
    let key: String
    let length: Int
  }

  private(set) var files: [File] = []
  private let loadOrdinaryWords: @Sendable () -> OrdinaryEnglishWords?

  package var isEmpty: Bool { files.isEmpty }

  package init(
    texts: [String],
    loadOrdinaryWords: @escaping @Sendable () -> OrdinaryEnglishWords? = {
      OrdinaryEnglishWords.shared
    }
  ) {
    self.loadOrdinaryWords = loadOrdinaryWords
    var known: Set<String> = []
    for line in texts.flatMap({ $0.split(whereSeparator: \.isNewline) }) where line.contains(".") {
      for shown in Self.names(in: String(line)) where known.insert(shown).inserted { add(shown) }
    }
  }

  private mutating func add(_ shown: String) {
    guard let dot = shown.lastIndex(of: ".") else { return }
    let stem = Self.spoken(Self.parts(String(shown[..<dot])).map { ($0, 0) }).map(\.text)
    let ending = String(shown[shown.index(after: dot)...])
    let key = stem.joined()
    let isDotfile = dot == shown.startIndex && Self.isDotfile(shown)
    // "a.m" is no file.
    guard isDotfile || (!key.isEmpty && (ending.count > 1 || key.count > 1)) else { return }
    files.append(
      File(shown: shown, stem: stem, ending: ending.lowercased(), key: key, length: key.count))
  }

  // MARK: - Applying edits

  /// Applies `edits(in:saved:)` from right to left.
  package func applying(to text: String, saved: [String] = []) -> String {
    let found = edits(in: text, saved: saved)
    guard !found.isEmpty else { return text }
    var out = text
    for edit in found.reversed() {
      out.replaceSubrange(edit.range, with: edit.shown)
    }
    return out
  }

  /// What changes in `text`, from left to right.
  ///
  /// - Parameter saved: the words the user added. A name on screen never replaces one.
  package func edits(
    in text: String, saved: [String] = []
  ) -> [(range: Range<String.Index>, shown: String)] {
    guard !files.isEmpty else { return [] }
    let found = matches(in: text)
    guard !found.isEmpty else { return [] }
    let savedSet = Set(saved)
    let own = saved.map {
      Self.spoken(Self.parts($0).map { ($0, 0) }).map(\.text).joined()
    }.filter { !$0.isEmpty }
    let savedHits = Self.savedMatches(saved, in: text)
    return found.sorted { $0.range.lowerBound < $1.range.lowerBound }.compactMap { match in
      let said = Self.spoken(
        Self.words(String(text[match.range])).flatMap(\.parts).map { ($0, 0) }
      ).map(\.text).joined()
      let shown = Self.spoken(Self.parts(match.file.shown).map { ($0, 0) }).map(\.text).joined()
      guard !own.contains(where: { said.contains($0) && !shown.contains($0) }),
        !Self.isProtectedBySaved(
          match: match, shown: shown, in: text, savedSet: savedSet, savedHits: savedHits)
      else { return nil }
      let range = Self.withCodeMarks(match.range, in: text)
      return text[range] == match.file.shown ? nil : (range, match.file.shown)
    }
  }

  private static func isProtectedBySaved(
    match: Match, shown: String, in text: String, savedSet: Set<String>, savedHits: [SavedHit]
  ) -> Bool {
    for hit in savedHits where hit.range.overlaps(match.range) {
      if savedSet.contains(String(text[hit.range]))
        && !match.file.shown.contains(String(text[hit.range.clamped(to: match.range)]))
      {
        return true
      }
      if hit.isExactPlain {
        let clamped = spoken(
          parts(String(text[hit.range.clamped(to: match.range)])).map { ($0, 0) }
        ).map(\.text).joined()
        if !shown.contains(clamped) { return true }
      } else {
        if hit.spokenParts.count == hit.tokenRanges.count {
          let overlappingParts = hit.tokenRanges.enumerated().compactMap { index, tokenRange in
            tokenRange.overlaps(match.range) ? hit.spokenParts[index] : nil
          }
          if overlappingParts.contains(where: { !shown.contains($0) }) { return true }
        } else if !shown.contains(hit.joined) {
          return true
        }
      }
    }
    return false
  }

  /// Whether a `NearbyNames` candidate conflicts with a user-saved word or phrase so `NearbyNames`
  /// does not rewrite part of a saved entry (e.g. `"Session Store"` vs `"SessionStore"` or
  /// `"Kellar"` from `Kellar.swift` overwriting `"Brian Keller"`), while allowing a saved target
  /// (or a case/diacritic/token-subset variant like `"caoimhe"` vs `"Caoimhe"` or `"Ananya"` vs
  /// `"Ananya Rao"`) to be corrected to its visible spelling (`macos-5772-saved-name-screen-write`).
  static func conflictsWithSaved(_ name: String, savedWords: [String]) -> Bool {
    guard !savedWords.isEmpty else { return false }
    let nameTokens = foldedSeparatorTokens(name)
    let nameParts = parts(name)
    let nameJoined = nameParts.joined()
    let candidate = plainName(name)
    guard !candidate.isEmpty, !nameTokens.isEmpty else { return false }
    let nameHasDiacritics = containsDiacritics(name)
    for saved in savedWords {
      let savedTokens = foldedSeparatorTokens(saved)
      guard !savedTokens.isEmpty else { continue }
      if savedTokens == nameTokens {
        // Preserve user-saved diacritics against an unaccented screen spelling.
        if containsDiacritics(saved) && !nameHasDiacritics { return true }
        continue
      }
      if isContiguousTokenSubset(savedTokens, of: nameTokens)
        || isContiguousTokenSubset(nameTokens, of: savedTokens)
      {
        continue
      }
      let savedParts = parts(saved)
      if savedParts.joined() == nameJoined { return true }
      if nameTokens.count == 1,
        savedParts.contains(where: {
          let p = plainName($0)
          return p == candidate || FileSound.likeness(p, candidate) >= 0.85
        })
      {
        return true
      }
    }
    return false
  }

  private static func foldedSeparatorTokens(_ text: String) -> [String] {
    text.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
      .map { plainToken(String($0)) }
      .filter { !$0.isEmpty }
  }

  private static func plainToken(_ word: String) -> String {
    let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    var out = ""
    for ch in folded {
      switch ch {
      case "ß": out += "ss"
      case "ø": out += "o"
      case "ł": out += "l"
      case "æ": out += "ae"
      case "œ": out += "oe"
      case "đ", "ð": out += "d"
      case "þ": out += "th"
      default: if ch.isASCII, ch.isLetter || ch.isNumber { out.append(ch) }
      }
    }
    return out
  }

  private static func containsDiacritics(_ text: String) -> Bool {
    text.folding(options: .diacriticInsensitive, locale: nil) != text
  }

  private static func isContiguousTokenSubset(_ needle: [String], of haystack: [String]) -> Bool {
    guard !needle.isEmpty, needle.count < haystack.count else { return false }
    for start in 0...(haystack.count - needle.count) {
      if Array(haystack[start..<(start + needle.count)]) == needle { return true }
    }
    return false
  }

  /// Whether `text` begins with a leading-dot filename (such as `.gitignore`, `.env`, or
  /// `.eslintrc.json`) so `InsertionSpacing` keeps a space before it after a word.
  package static func startsWithDotfile(_ text: String) -> Bool {
    guard text.hasPrefix(".") else { return false }
    let token = String(text.prefix { !$0.isWhitespace })
    let trimmed = String(token.reversed().drop { ".,;:!?)]}\"'".contains($0) }.reversed())
    return isDotfile(trimmed)
      || (trimmed.hasPrefix(".") && !trimmed.dropFirst().hasPrefix(".") && isFile(trimmed))
  }

  /// The AI polish puts a file name between backticks now and then. Nobody said them.
  private static func withCodeMarks(
    _ range: Range<String.Index>, in text: String
  ) -> Range<String.Index> {
    guard range.lowerBound > text.startIndex, range.upperBound < text.endIndex,
      text[text.index(before: range.lowerBound)] == "`", text[range.upperBound] == "`"
    else { return range }
    return text.index(before: range.lowerBound)..<text.index(after: range.upperBound)
  }

  private struct Match {
    let file: File
    let range: Range<String.Index>
    /// The first word after it.
    let next: Int
    let isExact: Bool
    let score: Double

    /// Of two names that both fit as they are, the longer one was said.
    var rank: (Int, Double) { (isExact ? file.length : 0, score) }
  }

  private func matches(in text: String) -> [Match] {
    let words = Self.words(text)
    var found: [Match] = []
    var free = 0
    for ending in Self.endings(in: words) where ending.stemEnd >= free {
      guard let match = best(for: ending, in: words, from: free) else { continue }
      // "Node.js" is spoken of far more often than a file of that name is.
      if match.file.ending == "js", FileEndings.scriptProducts.contains(match.file.key) {
        continue
      }
      found.append(match)
      free = match.next
    }
    return found
  }

  private static func record(_ candidate: Match, top: inout Match?, second: inout Match?) {
    if candidate.rank > top?.rank ?? (0, 0) {
      (top, second) = (candidate, top)
    } else if candidate.rank > second?.rank ?? (0, 0) {
      second = candidate
    }
  }

  private func best(for ending: Ending, in words: [Word], from free: Int) -> Match? {
    var fits: [String: (reading: Ending.Reading, fit: Double)] = [:]
    for name in Set(files.map(\.ending)) {
      for reading in ending.readings {
        let fit = FileEndings.fit(reading.said, name, strict: !ending.isMarked)
        if fit > fits[name]?.fit ?? 0 { fits[name] = (reading, fit) }
      }
    }
    guard !fits.isEmpty else { return nil }
    let said = ending.stem(in: words, from: free)
    let texts = said.map(\.text)
    // A name begins with a word: "stringUtils.ts" is not `utils.ts`.
    let begins = said.indices.map { $0 == 0 || said[$0].word != said[$0 - 1].word }
    var top: Match?
    var second: Match?
    var cachedOrdinary: OrdinaryEnglishWords?
    var loadedOrdinary = false
    let isKnownWord: (String) -> Bool = { word in
      if FileWords.months.contains(word) { return true }
      if !loadedOrdinary {
        loadedOrdinary = true
        cachedOrdinary = loadOrdinaryWords()
      }
      return cachedOrdinary?.contains(word) ?? true
    }

    for file in files {
      guard let (reading, fit) = fits[file.ending] else { continue }
      if file.stem.isEmpty {
        guard ending.isMarked, ending.stemTail.isEmpty else { continue }
        let marker = words[ending.stemEnd].text.lowercased()
        guard marker == "dot" || marker.hasPrefix(".") else { continue }
        let first = ending.stemEnd
        let match = Match(
          file: file, range: words[first].core.lowerBound..<words[reading.last].core.upperBound,
          next: reading.last + 1, isExact: fit == 1, score: fit)
        Self.record(match, top: &top, second: &second)
        continue
      }
      if !ending.isMarked,
        !(file.stem.count < 2 ? FileEndings.saidWithoutDot : FileEndings.longSaidWithoutDot)
          .contains(file.ending)
      {
        continue
      }
      guard
        let (count, likeness) = Self.likeness(
          texts, file, begins: begins, exactly: !ending.isMarked, isKnownWord: isKnownWord)
      else { continue }
      var first = said[said.count - count].word
      if !ending.isMarked, reading.said == "jason",
        !Self.isSettingsFile(file, at: first, in: words)
      {
        continue
      }
      if file.shown.hasPrefix("."), first > free, words[first - 1].text.lowercased() == "dot",
        !words[first - 1].endsPhrase
      {
        first -= 1
      }
      let match = Match(
        file: file, range: words[first].core.lowerBound..<words[reading.last].core.upperBound,
        next: reading.last + 1, isExact: likeness == 1, score: likeness * fit)
      Self.record(match, top: &top, second: &second)
    }
    guard let top, let second, second.rank.0 == top.rank.0 else { return top }
    return top.score - second.score >= 0.05 ? top : nil
  }

  /// Whether "package Jason" is a file and not a person: "contact Jason" and "the package Jason sent"
  /// are about somebody.
  private static func isSettingsFile(_ file: File, at first: Int, in words: [Word]) -> Bool {
    guard FileEndings.saidAsJason.contains(file.key) else { return false }
    // "The large brown package Jason sent", but "check the version in package Jason".
    let start = words[..<first].last { $0.endsPhrase || $0.isDeterminer || $0.startsPlace }
    return start.map { $0.endsPhrase || !$0.isDeterminer } ?? true
  }

  // MARK: - How alike

  /// How many of the last parts of `said` are the name of `file`, and how alike they are: 1 for the same
  /// letters and numbers. Nil when it is another file. `begins` tells where a name may begin.
  static func likeness(
    _ said: [String], _ file: File, begins: [Bool], exactly: Bool,
    isKnownWord: (String) -> Bool
  ) -> (count: Int, likeness: Double)? {
    var letters = 0
    for count in 1..<max(1, said.count + 1) {
      letters += said[said.count - count].count
      if letters == file.length, begins[said.count - count], said.suffix(count).joined() == file.key
      {
        return (count, 1)
      }
      if letters >= file.length { break }
    }
    guard !exactly, file.length >= 5 else { return nil }
    let stem = file.stem
    let most = min(said.count, stem.count * 2 + 1)
    // best[i][j]: the last i said parts are the last j parts of the name.
    var best = [[Double]](repeating: Array(repeating: -1, count: stem.count + 1), count: most + 1)
    best[0][0] = 0
    for i in 0..<most {
      for j in 0..<stem.count where best[i][j] >= 0 {
        for (heard, shown) in [(1, 1), (2, 1), (1, 2), (3, 1)]
        where i + heard <= most && j + shown <= stem.count {
          let (a, b) = (said.count - i, stem.count - j)
          let alike = wordLikeness(
            said[a - heard..<a], stem[b - shown..<b], isKnownWord: isKnownWord)
          guard alike > 0 else { continue }
          let score = best[i][j] + alike * Double(stem[b - shown..<b].reduce(0) { $0 + $1.count })
          best[i + heard][j + shown] = max(score, best[i + heard][j + shown])
        }
      }
    }
    let top = (1..<max(1, most + 1)).filter { begins[said.count - $0] }.max {
      best[$0][stem.count] < best[$1][stem.count]
    }
    guard let top else { return nil }
    let likeness = min(0.99, best[top][stem.count] / Double(file.length))
    return likeness >= 0.76 ? (top, likeness) : nil
  }

  private static func wordLikeness(
    _ said: ArraySlice<String>, _ stem: ArraySlice<String>, isKnownWord: (String) -> Bool
  ) -> Double {
    let (heard, shown) = (said.joined(), stem.joined())
    if heard == shown { return 1 }
    if (said + stem).contains(where: { $0.first?.isNumber == true }) { return 0 }
    let alike = FileSound.likeness(heard, shown)
    guard said.count == 1, stem.count == 1 else {
      guard alike >= 0.7 else { return 0 }
      // "runbook old" is not `runbook`: one of the words is the name already.
      let alone =
        said.count > 1
        ? said.map { FileSound.likeness($0, shown) }
        : stem.map { FileSound.likeness(heard, $0) }
      return alone.contains { $0 >= max(alike, 0.9) } ? 0 : alike
    }
    // Two words that everybody knows are two words, unless they sound the same.
    let least = isKnownWord(heard) && isKnownWord(shown) ? 0.85 : 0.55
    return alike >= least ? alike : 0
  }
}

// MARK: - Words and visible names

extension NearbyFileNames {
  struct Word {
    /// Without the marks around it. A dot in front stays: `.gitignore`, `.go`.
    let text: String
    let core: Range<String.Index>
    let parts: [String]
    /// A mark follows: a spoken name does not run across it.
    var endsPhrase = false

    var isDeterminer: Bool { NearbyFileNames.determiners.contains(text.lowercased()) }
    /// "In", "because": what the words before it describe is over.
    var startsPlace: Bool { NearbyFileNames.connectors.contains(text.lowercased()) }
  }

  static func words(_ text: String) -> [Word] {
    var words: [Word] = []
    var end = text.startIndex
    for piece in text.split(whereSeparator: \.isWhitespace) {
      if !words.isEmpty, text[end..<piece.startIndex].contains(where: \.isNewline) {
        words[words.count - 1].endsPhrase = true
      }
      end = piece.endIndex
      guard var start = piece.firstIndex(where: isWordCharacter),
        let last = piece.lastIndex(where: isWordCharacter)
      else {
        // A dash between two words.
        if !words.isEmpty { words[words.count - 1].endsPhrase = true }
        continue
      }
      if start > piece.startIndex {
        let dot = piece.index(before: start)
        if piece[dot] == ".", dot == piece.startIndex || piece[piece.index(before: dot)] != "." {
          start = dot
        }
      }
      let core = start..<piece.index(after: last)
      let word = String(piece[core])
      words.append(
        Word(
          text: word, core: core, parts: parts(word), endsPhrase: core.upperBound < piece.endIndex))
    }
    return words
  }

  private static func isWordCharacter(_ c: Character) -> Bool {
    c.isLetter || c.isNumber || c == "_"
  }

  /// Each file name of one line of the window.
  static func names(in line: String) -> [String] {
    let words = words(line)
    var names: [String] = []
    var phrase = 0
    for (i, word) in words.enumerated() {
      let isLast = i == words.count - 1
      defer { if word.endsPhrase { phrase = i + 1 } }
      // URLs and email addresses must not split on `:` or `/` into file names like `.rs` or `.sh`,
      // except `@2x`/`@3x` scaled image assets (`Icon@2x.png`).
      if word.text.contains("://") || word.text.lowercased().contains("www.")
        || (word.text.contains("@") && !isScaledAssetToken(word.text))
      {
        phrase = i + 1
        continue
      }
      guard word.text.contains(".") else { continue }
      var singleCandidates: [String] = []
      for run in word.text.split(whereSeparator: { !isWordCharacter($0) && !"-.+@~#".contains($0) })
      {
        if run.hasPrefix(".") {
          let rest = run.dropFirst()
          guard !rest.hasPrefix("."), let first = rest.first, isWordCharacter(first) else {
            continue
          }
          let candidate = String(run)
          if isDotfile(candidate) || isFile(candidate) { singleCandidates.append(candidate) }
          continue
        }
        let name = String(run.drop { !isWordCharacter($0) })
        // An ending nobody knows counts only when the name stands alone, as in a list of files.
        if isFile(name, orRare: words.count == 1 && name == word.text) {
          singleCandidates.append(name)
        }
      }
      var multiCandidates: [String] = []
      if isLast || word.endsPhrase, isFile(word.text) {
        for rawFirst in Set([isLast ? 0 : phrase, phrase]) where rawFirst < i {
          var first = rawFirst
          while first < i, isLeadingProseWord(words[first].text) {
            first += 1
          }
          guard first < i, i - first < 8 else { continue }
          let name = String(line[words[first].core.lowerBound..<word.core.upperBound])
          if name.allSatisfy(isOrdinary),
            name.count(where: { $0 == "(" }) == name.count(where: { $0 == ")" }),
            name.count(where: { $0 == "[" }) == name.count(where: { $0 == "]" })
          {
            multiCandidates.append(name)
          }
        }
      }
      if !multiCandidates.isEmpty {
        names.append(contentsOf: multiCandidates)
        names.append(contentsOf: singleCandidates.filter(isCodeStyleCandidate))
      } else {
        names.append(contentsOf: singleCandidates)
      }
    }
    return names
  }

  private static let scaledAssetExtensions: Set<String> = [
    "png", "jpg", "jpeg", "webp", "pdf", "svg", "heic", "gif", "tif", "tiff", "avif",
  ]

  private static func isScaledAssetToken(_ token: String) -> Bool {
    guard let at = token.lastIndex(of: "@") else { return false }
    let prefix = token[..<at]
    guard !prefix.isEmpty else { return false }
    let suffix = token[token.index(after: at)...].lowercased()
    for scale in ["2x.", "3x."] where suffix.hasPrefix(scale) {
      let rest = String(suffix.dropFirst(scale.count))
      let ext = rest.split(separator: ":", maxSplits: 1).first.map(String.init) ?? rest
      return scaledAssetExtensions.contains(ext)
    }
    return false
  }

  /// Keeps code-style filenames (`SessionStore.swift`, `0042_drop_flags.sql`, `Icon@2x.png`,
  /// `.gitignore`) when extracted from an ordinary sentence, while suppressing lowercase trailing
  /// words (`notes.docx` from `Meeting notes.docx`).
  private static func isCodeStyleCandidate(_ name: String) -> Bool {
    if name.hasPrefix(".") { return true }
    guard let dot = name.lastIndex(of: ".") else { return false }
    let stem = name[..<dot]
    guard stem.contains(where: \.isLetter) else { return false }
    if stem.contains(where: { $0 == "_" || $0 == "-" || $0 == "@" || $0.isNumber }) {
      return true
    }
    if stem.contains(where: \.isLowercase), stem.dropFirst().contains(where: \.isUppercase) {
      return true
    }
    return stem.count >= 3 && stem.allSatisfy(\.isUppercase)
  }

  private static func isLeadingProseWord(_ word: String) -> Bool {
    let lower = word.lowercased()
    return determiners.contains(lower) || connectors.contains(lower) || proseOpeners.contains(lower)
  }

  /// Only plain ASCII/keyboard marks count as an ordinary file name with spaces.
  private static func isOrdinary(_ c: Character) -> Bool {
    c.unicodeScalars.allSatisfy { part in
      guard part.isASCII else { return part.properties.generalCategory != .control }
      return isWordCharacter(Character(part)) || " -.,+@#%&'()[]".unicodeScalars.contains(part)
    }
  }

  private static func isDotfile(_ name: String) -> Bool {
    guard name.hasPrefix(".") else { return false }
    let tail = name.dropFirst()
    guard !tail.contains("."), tail.count >= 3, let first = tail.first, first.isLetter else {
      return false
    }
    let lower = tail.lowercased()
    guard !FileEndings.web.contains(lower) else { return false }
    guard lower == "env" || !FileEndings.known.contains(lower) else { return false }
    return tail.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
  }

  private static func isFile(_ name: String, orRare: Bool = false) -> Bool {
    guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return false }
    let ending = name[name.index(after: dot)...].lowercased()
    guard !FileEndings.web.contains(ending) else { return false }
    return FileEndings.known.contains(ending)
      || (orRare && (2...6).contains(ending.count)
        && ending.allSatisfy { $0.isASCII && $0.isLetter }
        && name.contains { "_-".contains($0) || $0.isNumber })
  }

  // MARK: - Spoken endings

  struct Ending {
    /// "dot swift" or ".swift". Else only the ending was said: "package json".
    let isMarked: Bool
    /// The first word that is not wholly part of the name before the ending.
    let stemEnd: Int
    /// What the word at `stemEnd` holds of the name: "Run" of "Run.png".
    var stemTail: [String] = []
    let readings: [Reading]

    struct Reading {
      let said: String
      /// The last word of the ending.
      let last: Int
    }

    /// What was said before the ending, up to the nearest mark or `free`, with the word of each part.
    func stem(in words: [Word], from free: Int) -> [(text: String, word: Int)] {
      var first = stemEnd
      while first > free, stemEnd - first < 9, !words[first - 1].endsPhrase { first -= 1 }
      return NearbyFileNames.spoken(
        (first..<stemEnd).flatMap { i in words[i].parts.map { ($0, i) } }
          + stemTail.map { ($0, stemEnd) })
    }
  }

  static func endings(in words: [Word]) -> [Ending] {
    /// `begin` and up to `most` words from `i` on, each number of words as one reading.
    func readings(_ begin: String = "", from i: Int, most: Int) -> [Ending.Reading] {
      var said = parts(begin)
      var out = begin.isEmpty ? [] : [Ending.Reading(said: joined(said), last: i - 1)]
      for next in i..<max(i, min(words.count, i + most)) {
        if words[next - 1].endsPhrase { break }
        said += words[next].parts
        out.append(Ending.Reading(said: joined(said), last: next))
      }
      return out
    }
    var out: [Ending] = []
    for (i, word) in words.enumerated() {
      let text = word.text
      for dot in text.indices
      where text[dot] == "." && (i > 0 || dot > text.startIndex || text.hasPrefix(".")) {
        let tail = String(text[text.index(after: dot)...])
        guard tail.first.map({ $0.isLetter || $0.isNumber }) == true else { continue }
        out.append(
          Ending(
            isMarked: true, stemEnd: i, stemTail: parts(String(text[..<dot])),
            readings: readings(tail, from: i + 1, most: 2)))
      }
      if text.lowercased() == "dot" {
        out.append(Ending(isMarked: true, stemEnd: i, readings: readings(from: i + 1, most: 5)))
      } else if i > 0, !words[i - 1].endsPhrase {
        out.append(Ending(isMarked: false, stemEnd: i, readings: readings(from: i, most: 4)))
      }
    }
    return out
  }

  private static let determiners: Set<String> = [
    "a", "an", "the", "this", "that", "my", "your", "our", "his", "her", "their", "every", "each",
    "any", "some", "which", "what", "whose", "no", "all", "both",
  ]
  private static let connectors: Set<String> = [
    "and", "or", "in", "into", "inside", "on", "to", "from", "of", "for", "with", "without", "at",
    "by", "via", "about", "like", "than", "then", "because", "if", "when", "while", "where", "is",
    "are", "not",
  ]
  private static let proseOpeners: Set<String> = [
    "see", "open", "check", "edit", "look", "read", "write", "send", "use", "try", "visit",
    "update", "port", "attached", "delete", "create", "run",
  ]

  // MARK: - Parts of a name

  /// Lower case ASCII-folded parts: split at case changes, numbers and marks.
  static func parts(_ text: String) -> [String] {
    var out: [String] = []
    var current = ""
    let letters = Array(text)
    for (i, letter) in letters.enumerated() {
      guard letter.isLetter || letter.isNumber else {
        if !current.isEmpty { out.append(current) }
        // "P&L" is said as `PnL`.
        if letter == "&" { out.append("n") }
        current = ""
        continue
      }
      if let last = current.last {
        let isLowerNext = i + 1 < letters.count && letters[i + 1].isLowercase
        if last.isNumber != letter.isNumber
          || (letter.isUppercase && (last.isLowercase || (last.isUppercase && isLowerNext)))
        {
          out.append(current)
          current = ""
        }
      }
      current.append(letter)
    }
    if !current.isEmpty { out.append(current) }
    return out.map {
      $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }
  }

  private static func joined(_ parts: [String]) -> String {
    spoken(parts.map { ($0, 0) }).map(\.text).joined()
  }

  /// The parts as somebody says them: numbers as digits, without the words that only name a mark.
  static func spoken(_ parts: [(text: String, word: Int)]) -> [(text: String, word: Int)] {
    var out: [(text: String, word: Int)] = []
    var digits = ""
    var start = 0
    func close() {
      guard !digits.isEmpty else { return }
      let short = digits.drop { $0 == "0" }
      out.append((short.isEmpty ? "0" : String(short), start))
      digits = ""
    }
    var i = 0
    while i < parts.count {
      let (part, word) = parts[i]
      let next = i + 1 < parts.count ? parts[i + 1].text : ""
      i += 1
      if digits.isEmpty { start = word }
      if part.first?.isNumber == true {
        digits += part
      } else if part == "oh", units[next] != nil || next.first?.isNumber == true {
        digits += "0"
      } else if let ten = tens[part] {
        let unit = units[next].flatMap { (1...9).contains($0) ? $0 : nil }
        digits += String(ten + (unit ?? 0))
        if unit != nil { i += 1 }
      } else if let unit = units[part] {
        digits += String(unit)
      } else if !marks.contains(part) {
        close()
        out.append((part == "version" ? "v" : part, word))
      }
    }
    close()
    return out
  }

  private static let marks: Set<String> = ["dash", "hyphen", "underscore", "dot"]
  private static let units = numbered(
    """
    zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen
    seventeen eighteen nineteen
    """
  ) { $0 }
  private static let tens = numbered("twenty thirty forty fifty sixty seventy eighty ninety") {
    ($0 + 2) * 10
  }

  private static func numbered(_ words: String, _ value: (Int) -> Int) -> [String: Int] {
    Dictionary(
      uniqueKeysWithValues: words.split(whereSeparator: \.isWhitespace).enumerated().map {
        (String($1), value($0))
      })
  }

  // MARK: - Saved phrase protection

  private struct SavedHit {
    let range: Range<String.Index>
    let tokenRanges: [Range<String.Index>]
    let spokenParts: [String]
    let joined: String
    let isExactPlain: Bool
  }

  private struct Piece {
    let bare: String
    let core: Range<String.Index>
  }

  private static func savedMatches(ofEntry saved: [String]) -> [(
    spokenParts: [String], joined: String, plain: String
  )] {
    saved.compactMap { word in
      let spokenParts = spoken(parts(word).map { ($0, 0) }).map(\.text)
      let joined = spokenParts.joined()
      let plain = plainName(word)
      guard !joined.isEmpty || !plain.isEmpty else { return nil }
      return (spokenParts, joined, plain)
    }
  }

  private static func savedMatches(_ saved: [String], in text: String) -> [SavedHit] {
    let entries = savedMatches(ofEntry: saved)
    guard !entries.isEmpty else { return [] }
    let tokens = pieces(text)
    let tokenPlain = tokens.map { plainName($0.bare) }
    let tokenSpoken = tokens.map {
      spoken(parts($0.bare).map { ($0, 0) }).map(\.text).joined()
    }
    var hits: [SavedHit] = []
    for entry in entries {
      let maxTokens = max(entry.spokenParts.count + 2, 2)
      for first in tokens.indices where !tokenPlain[first].isEmpty || !tokenSpoken[first].isEmpty {
        var joinedPlain = ""
        var joinedSpoken = ""
        for last in first..<min(tokens.count, first + maxTokens) {
          joinedPlain += tokenPlain[last]
          joinedSpoken += tokenSpoken[last]
          let isExactPlain =
            (!entry.plain.isEmpty && joinedPlain == entry.plain)
            || (!entry.joined.isEmpty && joinedSpoken == entry.joined)
          let isPhoneticMatch =
            !isExactPlain && entry.joined.count >= 4 && joinedSpoken.count >= 4
            && FileSound.likeness(joinedSpoken, entry.joined) >= 0.85
          guard isExactPlain || isPhoneticMatch else { continue }
          let tokenRanges = (first...last).map { i in
            span(tokens[i...i], in: text)
          }
          hits.append(
            SavedHit(
              range: span(tokens[first...last], in: text),
              tokenRanges: tokenRanges,
              spokenParts: entry.spokenParts,
              joined: entry.joined,
              isExactPlain: isExactPlain))
        }
      }
    }
    return hits
  }

  private static func pieces(_ text: String) -> [Piece] {
    var out: [Piece] = []
    var start = text.startIndex
    while start < text.endIndex {
      guard !text[start].isWhitespace else {
        start = text.index(after: start)
        continue
      }
      let end = text[start...].firstIndex(where: \.isWhitespace) ?? text.endIndex
      var (lower, upper) = (start, end)
      while lower < upper, !isPieceCharacter(text[lower]) {
        let next = text.index(after: lower)
        if text[lower] == ".", next < upper, isPieceCharacter(text[next]) { break }
        lower = next
      }
      while upper > lower, !isPieceCharacter(text[text.index(before: upper)]) {
        upper = text.index(before: upper)
      }
      if lower < upper {
        let word = String(text[lower..<upper])
        out.append(Piece(bare: bare(word), core: lower..<upper))
      }
      start = end
    }
    return out
  }

  private static func isPieceCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber || character == "_" || character == "$"
  }

  private static func span(_ said: ArraySlice<Piece>, in text: String) -> Range<String.Index> {
    let (first, last) = (said[said.startIndex], said[said.endIndex - 1])
    let lengthDifference = last.bare.count - text[last.core].count
    let end = text.index(last.core.upperBound, offsetBy: lengthDifference)
    return first.core.lowerBound..<end
  }

  private static func bare(_ word: String) -> String {
    ["'s", "\u{2019}s"].contains(where: word.hasSuffix) ? String(word.dropLast(2)) : word
  }

  private static func plainName(_ word: String) -> String {
    let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    var out = ""
    for ch in folded {
      switch ch {
      case "ß": out += "ss"
      case "ø": out += "o"
      case "ł": out += "l"
      case "æ": out += "ae"
      case "œ": out += "oe"
      case "đ", "ð": out += "d"
      case "þ": out += "th"
      default: if ch.isASCII, ch.isLetter { out.append(ch) }
      }
    }
    return out
  }
}

// MARK: - Endings, phonetics, and word list

private enum FileWords {
  static let months: Set<String> = [
    "january", "february", "march", "april", "may", "june", "july", "august", "september",
    "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
    "sept", "oct", "nov", "dec",
  ]
}

private enum FileEndings {
  /// How surely `said` is the ending `ending`: 1 for the same letters, 0 for another one.
  ///
  /// - Parameter strict: without a spoken "dot" only the letters themselves count.
  static func fit(_ said: String, _ ending: String, strict: Bool = false) -> Double {
    if said == ending { return 1 }
    if isSpelled(said[...], ending[...]) || (said == "jason" && ending == "json") { return 0.98 }
    guard !strict else { return 0 }
    if words[ending]?.contains(said) == true { return 0.96 }
    // Another real ending or web TLD was said.
    guard said.count >= 2, !known.contains(said), !web.contains(said) else { return 0 }
    let letters = ending.map { letterNames[$0]?.first ?? String($0) }.joined()
    let likeness = max(
      ending.count < 3 ? 0 : FileSound.likeness(said, ending, anyStart: true),
      FileSound.likeness(said, letters, anyStart: true))
    return likeness >= 0.7 ? 0.9 * likeness : 0
  }

  /// "p d eff" for `pdf`: each letter as itself or by its name.
  private static func isSpelled(_ said: Substring, _ ending: Substring) -> Bool {
    guard let letter = ending.first else { return said.isEmpty }
    return ([String(letter)] + (letterNames[letter] ?? [])).contains {
      said.hasPrefix($0) && isSpelled(said.dropFirst($0.count), ending.dropFirst())
    }
  }

  private static let letterNames: [Character: [String]] = [
    "a": ["ay"], "b": ["bee", "be"], "c": ["cee", "see", "sea"], "d": ["dee", "de"], "e": ["ee"],
    "f": ["eff", "ef"], "g": ["gee"], "h": ["aitch"], "i": ["eye"], "j": ["jay"], "k": ["kay"],
    "l": ["ell", "el"], "m": ["em"], "n": ["en"], "o": ["oh"], "p": ["pee", "pe"],
    "q": ["cue", "queue"], "r": ["ar", "are"], "s": ["ess", "es"], "t": ["tee", "tea", "te"],
    "u": ["you"], "v": ["vee", "we"], "w": ["doubleyou", "doubleu"], "x": ["ex"], "y": ["why"],
    "z": ["zee", "zed"],
  ]

  /// Endings that are said as a word.
  private static let words: [String: Set<String>] = [
    "py": ["pie", "pi"], "md": ["markdown"], "yaml": ["yml"], "yml": ["yaml"], "jpg": ["jpeg"],
    "jpeg": ["jpg"], "tif": ["tiff"], "tiff": ["tif"], "htm": ["html"], "html": ["htm"],
    "docx": ["doc", "docs"], "xlsx": ["xls", "excel"], "pptx": ["ppt"], "sh": ["shell"],
    "rs": ["rust"], "rb": ["ruby"], "sql": ["sequel"],
  ]

  /// These endings are also said without the "dot": "package json". They mean nothing but a kind of
  /// file: "the front door lock" is no `front_door.lock`.
  static let saidWithoutDot: Set<String> = [
    "json", "md", "yaml", "yml", "toml", "py", "ts", "tsx", "js", "jsx",
  ]
  /// The same for names of two words and more. "The budget PDF" is common speech.
  static let longSaidWithoutDot = saidWithoutDot.union([
    "pdf", "doc", "docx", "xls", "xlsx", "csv", "tsv", "ppt", "pptx", "txt", "rtf", "png", "jpg",
    "jpeg", "gif", "svg", "heic", "webp", "mp3", "mp4", "m4a", "wav", "mov", "html", "htm", "css",
    "scss", "sql", "xml", "jsonl", "ipynb",
  ])

  /// Files whose name nobody puts in front of a person called Jason.
  static let saidAsJason: Set<String> = [
    "package", "packagelock", "tsconfig", "jsconfig", "composer", "manifest", "config", "settings",
  ]

  /// Products that are named like a file.
  static let scriptProducts: Set<String> = [
    "node", "next", "vue", "nuxt", "react", "three", "3", "chart", "express", "d3", "p5", "ember",
    "backbone", "alpine", "angular", "discord", "moment", "solid", "nest", "electron",
  ]

  /// Web TLDs excluded so spoken URLs never convert into file names.
  static let web: Set<String> = [
    "com", "org", "net", "io", "co", "ai", "dev", "app", "edu", "gov", "us", "uk", "de", "fr",
    "es", "me", "tv", "info",
  ]

  static let known = Set(
    """
    swift ts tsx js jsx mjs cjs py rb go rs java kt kts c h cpp hpp cc m mm cs php sh zsh bash ps1
    bat sql json jsonl ndjson geojson yaml yml toml xml html htm css scss sass less vue svelte astro
    md mdx txt log env ini cfg conf lock gradle plist entitlements xcconfig xcstrings strings
    storyboard xib xcodeproj xcworkspace pbxproj xcprivacy xcframework resolved metal ipynb r lua
    dart ex exs erl tf tfvars hcl proto prisma graphql scala clj hs pl groovy nix wasm sol zig jl
    csv tsv parquet db sqlite pdf doc docx odt rtf xls xlsx ods ppt pptx key pages numbers epub
    mobi tex bib png jpg jpeg gif svg heic webp tif tiff bmp raw psd sketch fig xd indd eps icns avif
    blend stl obj step dwg mp3 mp4 m4a m4v wav aif aiff flac ogg mov avi mkv webm srt vtt aep prproj
    zip gz tar tgz 7z rar dmg pkg iso exe msi apk ipa jar deb rpm bin dll so dylib map ttf otf woff
    woff2 ics vcf eml msg bak tmp diff patch pem crt cer p12 har arb webmanifest csproj sln onnx
    gguf safetensors mlmodel pt pkl npy npz mod sum
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

private enum FileSound {
  /// 1 for the same sounds, 0 for nothing in common. A number has no other spelling: it is equal or it
  /// is not.
  ///
  /// - Parameter anyStart: true for the letters of a file ending, which are said without a pause.
  static func likeness(_ a: String, _ b: String, anyStart: Bool = false) -> Double {
    let (a, b) = (sounds(a), sounds(b))
    guard !a.isEmpty, !b.isEmpty, anyStart || change(consonant(a), consonant(b)) <= 0.5 else {
      return 0
    }
    var row = [0.0]
    for sound in b { row.append(row[row.count - 1] + missing(sound)) }
    for x in a {
      var next = [row[0] + missing(x)]
      for (j, y) in b.enumerated() {
        next.append(min(row[j] + change(x, y), row[j + 1] + missing(x), next[j] + missing(y)))
      }
      row = next
    }
    return max(0, 1 - row[b.count] / Double(max(a.count, b.count)))
  }

  /// The first consonant when it is one of the first two sounds. A speech engine misses the end or the
  /// middle of a word, almost never this one.
  private static func consonant(_ sounds: [Character]) -> Character {
    sounds.prefix(2).first { !vowels.contains($0) && $0 != "h" } ?? sounds[0]
  }

  /// One sign for one sound: `S` is sh or ch, `k` is also a hard c and q.
  static func sounds(_ word: String) -> [Character] {
    let letters = Array(
      word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    var out: [Character] = []
    var i = 0
    while i < letters.count {
      var signs: [Character] = []
      var length = 0
      for size in [3, 2] where length == 0 && i + size <= letters.count {
        if let found = groups[String(letters[i..<i + size])] { (signs, length) = (found, size) }
      }
      if length == 0 {
        length = 1
        switch letters[i] {
        case "c": signs = [i + 1 < letters.count && "eiy".contains(letters[i + 1]) ? "s" : "k"]
        case "q": signs = ["k"]
        case "z": signs = ["s"]
        case "y": signs = ["i"]
        case "x": signs = i == 0 ? ["s"] : ["k", "s"]
        default: signs = [letters[i]]
        }
      }
      // A letter that is written twice is one sound. A number is not.
      for sign in signs where out.last != sign || sign.isNumber { out.append(sign) }
      i += length
    }
    if out.count > 2, out.last == "e" { out.removeLast() }
    return out
  }

  private static let groups: [String: [Character]] = [
    "tch": ["S"], "sch": ["S"], "sh": ["S"], "ch": ["S"], "ph": ["f"], "ck": ["k"], "wh": ["w"],
    "wr": ["r"], "kn": ["n"], "gh": [], "th": ["t"], "dg": ["j"], "qu": ["k", "w"], "ee": ["i"],
    "ea": ["i"], "oo": ["u"], "ou": ["u"], "ow": ["o"],
  ]

  private static let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
  private static let near: Set<Set<Character>> = [
    ["b", "p"], ["d", "t"], ["g", "k"], ["f", "v"], ["m", "n"], ["s", "S"], ["j", "S"],
    ["g", "j"], ["v", "w"],
  ]

  private static func missing(_ sound: Character) -> Double {
    if sound.isNumber { return 100 }
    // Many people do not say an r at the end of a syllable.
    return vowels.contains(sound) || sound == "h" || sound == "r" ? 0.5 : 1
  }

  private static func change(_ a: Character, _ b: Character) -> Double {
    if a == b { return 0 }
    if a.isNumber || b.isNumber { return 100 }
    if vowels.contains(a), vowels.contains(b) { return 0.3 }
    return near.contains([a, b]) ? 0.5 : 1
  }
}
