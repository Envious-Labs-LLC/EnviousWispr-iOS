import Foundation

/// Deterministic post-polish emoji restorer.
///
/// Small on-device or cloud polish models can drop emoji present in the transcript. This value type
/// compares pre-polish text against polished text using bounded LCS alignment and re-inserts
/// dropped emoji runs at their original anchors without moving kept emoji.
public struct EmojiRestorer: Sendable {
  public static let maxInputUTF16 = 4_096
  public static let maxAlignmentTokens = 200
  public static let maxGraphemes = 2_048
  public static let maxEmojiClusters = 64

  public struct Result: Sendable, Equatable {
    public let text: String
    public let emojiInInput: Int
    public let dropped: Int
    public let restored: Int

    public init(text: String, emojiInInput: Int, dropped: Int, restored: Int) {
      self.text = text
      self.emojiInInput = emojiInInput
      self.dropped = dropped
      self.restored = restored
    }
  }

  public init() {}

  public func restore(prePolish: String, polished: String) -> String {
    restoreResult(prePolish: prePolish, polished: polished).text
  }

  public func restoreResult(prePolish: String, polished: String) -> Result {
    guard !polished.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return Result(text: polished, emojiInInput: 0, dropped: 0, restored: 0)
    }

    guard let before = Self.scan(prePolish) else {
      return Result(text: polished, emojiInInput: 0, dropped: 0, restored: 0)
    }

    let emojiInInput = before.emojiIndices.count
    if emojiInInput == 0 {
      return Result(text: polished, emojiInInput: 0, dropped: 0, restored: 0)
    }

    guard let after = Self.scan(polished) else {
      return Result(text: polished, emojiInInput: emojiInInput, dropped: 0, restored: 0)
    }

    let pre = before.chars
    let post = after.chars
    let preWords = before.words
    let postWords = after.words
    let preEmoji: [(idx: Int, glyph: String)] = before.emojiIndices.map { ($0, String(pre[$0])) }

    // Align tokens before matching emoji so occurrence disambiguation uses monotonic LCS anchors.
    let matchPost = Self.alignWords(preWords, postWords)

    func anchorWord(_ words: [WTok], _ idx: Int) -> Int? {
      var ans: Int?
      for (wIdx, w) in words.enumerated() {
        if w.end <= idx { ans = wIdx } else { break }
      }
      return ans
    }

    let preAnchorWord: [Int?] = preEmoji.map { anchorWord(preWords, $0.idx) }
    var postGlyphs: [(glyph: String, key: String, anchorWord: Int?, idx: Int, consumed: Bool)] = []
    for i in after.emojiIndices {
      let glyph = String(post[i])
      postGlyphs.append((glyph, Self.matchKey(glyph), anchorWord(postWords, i), i, false))
    }

    var keptPostIdx = [Int?](repeating: nil, count: preEmoji.count)

    func assignMatches(requireAlignedOccurrence: Bool, requireExactGlyph: Bool) {
      for (k, e) in preEmoji.enumerated() where keptPostIdx[k] == nil {
        let targetKey = requireExactGlyph ? e.glyph : Self.matchKey(e.glyph)
        let expectedPostAnchor: Int?
        if requireAlignedOccurrence {
          if let preAnchor = preAnchorWord[k] {
            guard let mapped = matchPost[preAnchor] else { continue }
            expectedPostAnchor = mapped
          } else {
            expectedPostAnchor = nil
          }
        } else {
          expectedPostAnchor = nil
        }
        if let j = postGlyphs.firstIndex(where: { postGlyph in
          guard !postGlyph.consumed else { return false }
          let postKey = requireExactGlyph ? postGlyph.glyph : postGlyph.key
          guard postKey == targetKey else { return false }
          if requireAlignedOccurrence {
            return postGlyph.anchorWord == expectedPostAnchor
          }
          return true
        }) {
          postGlyphs[j].consumed = true
          keptPostIdx[k] = postGlyphs[j].idx
        }
      }
    }

    assignMatches(requireAlignedOccurrence: true, requireExactGlyph: true)
    assignMatches(requireAlignedOccurrence: true, requireExactGlyph: false)
    assignMatches(requireAlignedOccurrence: false, requireExactGlyph: true)
    assignMatches(requireAlignedOccurrence: false, requireExactGlyph: false)

    let droppedCount = keptPostIdx.count(where: { $0 == nil })
    if droppedCount == 0 {
      return Result(text: polished, emojiInInput: emojiInInput, dropped: 0, restored: 0)
    }

    struct Run {
      let glyphs: String
      let startIdx: Int
      let endIdx: Int
      let preStart: Int
      let preEnd: Int
      let hadSpaceLeft: Bool
      let hadSpaceRight: Bool
    }

    var runs: [Run] = []
    var k = 0
    while k < preEmoji.count {
      if keptPostIdx[k] != nil {
        k += 1
        continue
      }
      let startIdx = preEmoji[k].idx
      var glyph = preEmoji[k].glyph
      var lastIdx = preEmoji[k].idx
      var kk = k + 1
      while kk < preEmoji.count, keptPostIdx[kk] == nil {
        let between = pre[(lastIdx + 1)..<preEmoji[kk].idx]
        if between.allSatisfy({ $0.isWhitespace }) {
          glyph += String(between) + preEmoji[kk].glyph
          lastIdx = preEmoji[kk].idx
          kk += 1
        } else {
          break
        }
      }
      let endIdx = lastIdx + 1
      let hadSpaceLeft = startIdx > 0 && pre[startIdx - 1].isWhitespace
      let hadSpaceRight = endIdx < pre.count && pre[endIdx].isWhitespace
      runs.append(
        Run(
          glyphs: glyph,
          startIdx: startIdx,
          endIdx: endIdx,
          preStart: k,
          preEnd: kk,
          hadSpaceLeft: hadSpaceLeft,
          hadSpaceRight: hadSpaceRight
        ))
      k = kk
    }

    func postImageStart(_ i: Int) -> Int? { matchPost[i].map { postWords[$0].start } }
    func postImageEnd(_ i: Int) -> Int? { matchPost[i].map { postWords[$0].end } }

    let preSentences = Self.sentenceSpans(pre)
    func sentenceOf(_ p: Int) -> (lo: Int, hi: Int) {
      for s in preSentences where p >= s.lo && p < s.hi { return s }
      return (0, pre.count)
    }

    func leftWordIn(_ p: Int, _ lo: Int) -> Int? {
      var ans: Int?
      for (idx, w) in preWords.enumerated() {
        if w.start < lo { continue }
        if w.end <= p { ans = idx } else { break }
      }
      return ans
    }

    func rightWordIn(_ p: Int, _ hi: Int) -> Int? {
      for (idx, w) in preWords.enumerated() where w.start >= p && w.end <= hi { return idx }
      return nil
    }

    func leftSeparator(_ start: Int) -> Bool {
      var i = start - 1
      while i >= 0, pre[i].isWhitespace { i -= 1 }
      guard i >= 0 else { return false }
      let c = pre[i]
      return !Self.isWordChar(c) && !Self.isEmoji(c) && !Self.boundTrailingSymbols.contains(c)
    }

    func preEnderRight(_ end: Int) -> Bool {
      var i = end
      while i < pre.count, pre[i].isWhitespace { i += 1 }
      guard i < pre.count else { return false }
      return Self.isEnder(pre[i])
    }

    func resolvePosCore(_ run: Run) -> Int {
      let sent = sentenceOf(run.startIdx)
      let leftW = leftWordIn(run.startIdx, sent.lo)
      let rightW = rightWordIn(run.endIdx, sent.hi)

      let hugLeft = !leftSeparator(run.startIdx)
      let rightSurvives = rightW.flatMap { postImageStart($0) } != nil
      let followBreak = rightSurvives && !preEnderRight(run.endIdx)
      let trailsSeparator = leftSeparator(run.startIdx) && !rightSurvives

      func afterLeft(_ e: Int) -> Int {
        var pos = Self.tokenEnd(post, e)
        if followBreak || trailsSeparator {
          while pos < post.count, Self.isEnder(post[pos]) { pos += 1 }
        }
        return pos
      }

      if hugLeft {
        if let l = leftW, let e = postImageEnd(l) { return afterLeft(e) }
      } else {
        if let r = rightW, let s = postImageStart(r) { return s }
        if rightW == nil, let l = leftW, let e = postImageEnd(l) { return afterLeft(e) }
      }

      func scanRange(_ lo: Int, _ hi: Int) -> Int? {
        var cands: [(idx: Int, left: Bool, dist: Int)] = []
        for (idx, w) in preWords.enumerated() where w.start >= lo && w.end <= hi {
          if w.end <= run.startIdx {
            cands.append((idx, true, run.startIdx - w.end))
          } else if w.start >= run.endIdx {
            cands.append((idx, false, w.start - run.endIdx))
          }
        }
        cands.sort {
          $0.dist != $1.dist ? $0.dist < $1.dist : ($0.left == hugLeft && $1.left != hugLeft)
        }
        for c in cands {
          if c.left, let e = postImageEnd(c.idx) { return afterLeft(e) }
          if !c.left, let s = postImageStart(c.idx) { return s }
        }
        return nil
      }
      return scanRange(sent.lo, sent.hi) ?? scanRange(0, pre.count) ?? post.count
    }

    func resolvePos(_ run: Run) -> Int {
      var pos = resolvePosCore(run)
      var lo = 0
      var hi = post.count
      if run.preStart > 0,
        let pidx = keptPostIdx[run.preStart - 1],
        pre[(preEmoji[run.preStart - 1].idx + 1)..<run.startIdx].allSatisfy({ $0.isWhitespace })
      {
        lo = pidx + 1
      }
      if run.preEnd < preEmoji.count,
        let pidx = keptPostIdx[run.preEnd],
        pre[run.endIdx..<preEmoji[run.preEnd].idx].allSatisfy({ $0.isWhitespace })
      {
        hi = pidx
        if run.endIdx == preEmoji[run.preEnd].idx {
          lo = max(lo, pidx)
        }
      }
      if lo <= hi { pos = min(max(pos, lo), hi) }
      for range in after.sentinelRanges where pos > range.lowerBound && pos < range.upperBound {
        pos = range.upperBound
      }
      return pos
    }

    var insertions: [(pos: Int, run: Run)] = []
    for run in runs { insertions.append((resolvePos(run), run)) }
    let ordered = insertions.enumerated().sorted {
      $0.element.pos != $1.element.pos ? $0.element.pos < $1.element.pos : $0.offset < $1.offset
    }.map { $0.element }

    var result: [Character] = []
    var cursor = 0
    for ins in ordered {
      let p = max(cursor, min(ins.pos, post.count))
      result.append(contentsOf: post[cursor..<p])
      var piece = ""
      if let lc = result.last, !lc.isWhitespace, !Self.isTrailingOpener(result) {
        let suppressLeft =
          (Self.isNoSpaceScript(lc) || Self.isEmoji(lc)) && !ins.run.hadSpaceLeft
        if !suppressLeft {
          piece += " "
        }
      }
      piece += ins.run.glyphs
      let rightChar = p < post.count ? post[p] : nil
      if let rc = rightChar, !rc.isWhitespace, !Self.noSpaceBefore.contains(rc) {
        let suppressRight =
          (Self.isNoSpaceScript(rc) || Self.isEmoji(rc)) && !ins.run.hadSpaceRight
        if !suppressRight {
          piece += " "
        }
      }
      result.append(contentsOf: Array(piece))
      cursor = p
    }
    result.append(contentsOf: post[cursor..<post.count])

    return Result(
      text: String(result),
      emojiInInput: emojiInInput,
      dropped: droppedCount,
      restored: droppedCount
    )
  }

  // MARK: - Scanning & Alignment Helpers

  private struct WTok {
    let key: String
    let start: Int
    let end: Int
  }

  private struct Prepared {
    let chars: [Character]
    let words: [WTok]
    let emojiIndices: [Int]
    let sentinelRanges: [Range<Int>]
  }

  private static let boundTrailingSymbols: Set<Character> = ["%", "°", "+", "#", "*", "‰"]
  private static let noSpaceBefore: Set<Character> = [
    ".", ",", "!", "?", ";", ":", ")", "]", "}", "%", "°", "'", "\u{2019}", "\u{2026}",
    "\"", "\u{201D}",
    "。", "！", "？", "，", "、", "；", "：", "）", "」", "』", "】", "》",
  ]
  private static let unambiguousOpeners: Set<Character> = [
    "(", "[", "{", "\u{201C}", "\u{2018}", "（", "「", "『", "【", "《",
  ]
  private static let ambiguousQuotes: Set<Character> = ["\"", "'"]

  private static func isTrailingOpener(_ result: [Character]) -> Bool {
    guard let lc = result.last else { return false }
    if unambiguousOpeners.contains(lc) { return true }
    if ambiguousQuotes.contains(lc) {
      guard let prev = result.dropLast().last else { return true }
      return prev.isWhitespace || unambiguousOpeners.contains(prev)
        || ambiguousQuotes.contains(prev)
    }
    return false
  }

  private static func isEmoji(_ c: Character) -> Bool {
    guard let s = c.unicodeScalars.first else { return false }
    let v = s.value
    if (0x0030...0x0039).contains(v) || v == 0x0023 || v == 0x002A
      || v == 0x00A9 || v == 0x00AE || v == 0x2122
    {
      return false
    }
    return s.properties.isEmoji
  }

  private static func matchKey(_ glyph: String) -> String {
    var out = String.UnicodeScalarView()
    for s in glyph.unicodeScalars {
      if s.value == 0xFE0F { continue }
      if (0x1F3FB...0x1F3FF).contains(s.value) { continue }
      out.append(s)
    }
    return String(out)
  }

  private static func isWordChar(_ c: Character) -> Bool {
    (c.isLetter || c.isNumber) && !isEmoji(c)
  }

  private static func isNoSpaceScript(_ c: Character) -> Bool {
    guard let v = c.unicodeScalars.first?.value else { return false }
    return (0x3040...0x30FF).contains(v)
      || (0x31F0...0x31FF).contains(v)
      || (0x3400...0x4DBF).contains(v)
      || (0x4E00...0x9FFF).contains(v)
      || (0xF900...0xFAFF).contains(v)
      || (0xFF66...0xFF9F).contains(v)
      || (0x20000...0x2EBEF).contains(v)
      || (0x0E00...0x0E7F).contains(v)
      || (0x0E80...0x0EFF).contains(v)
      || (0x1000...0x109F).contains(v)
      || (0x1780...0x17FF).contains(v)
  }

  private static func isEnder(_ c: Character) -> Bool {
    c == "." || c == "!" || c == "?" || c == "。" || c == "！" || c == "？"
  }

  private static func scan(_ text: String) -> Prepared? {
    guard text.utf16.count <= maxInputUTF16 else { return nil }
    var chars: [Character] = []
    var emojiIndices: [Int] = []
    for c in text {
      if chars.count >= maxGraphemes { return nil }
      if isEmoji(c) {
        if emojiIndices.count >= maxEmojiClusters { return nil }
        emojiIndices.append(chars.count)
      }
      chars.append(c)
    }
    guard let tokenized = wordTokens(chars, maxTokens: maxAlignmentTokens) else { return nil }
    return Prepared(
      chars: chars,
      words: tokenized.words,
      emojiIndices: emojiIndices,
      sentinelRanges: tokenized.sentinels
    )
  }

  private static func wordTokens(
    _ chars: [Character], maxTokens: Int
  ) -> (words: [WTok], sentinels: [Range<Int>])? {
    var out: [WTok] = []
    var sentinels: [Range<Int>] = []
    var i = 0
    let n = chars.count
    while i < n {
      guard isWordChar(chars[i]) else {
        i += 1
        continue
      }
      if out.count >= maxTokens { return nil }
      if isNoSpaceScript(chars[i]) {
        let start = i
        i += 1
        out.append(WTok(key: String(chars[start..<i]), start: start, end: i))
        continue
      }
      let start = i
      while i < n, isWordChar(chars[i]) { i += 1 }
      let isSentinel = i - start >= 6 && String(chars[start..<(start + 6)]) == "EWSNIP"
      if isSentinel {
        while i < n,
          isWordChar(chars[i])
            || (chars[i] == "_" && i + 1 < n
              && (isWordChar(chars[i + 1]) || chars[i + 1] == "_"))
        {
          i += 1
        }
      } else if i < n, chars[i] == "'" || chars[i] == "\u{2019}", i + 1 < n,
        isWordChar(chars[i + 1])
      {
        i += 1
        while i < n, isWordChar(chars[i]) { i += 1 }
      }
      let raw = String(chars[start..<i])
      if raw.hasPrefix("EWSNIP") {
        sentinels.append(start..<i)
      }
      let key = raw.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
      out.append(WTok(key: key, start: start, end: i))
    }
    return (out, sentinels)
  }

  private static func alignWords(_ pre: [WTok], _ post: [WTok]) -> [Int?] {
    let n = pre.count
    let m = post.count
    var matchPost = [Int?](repeating: nil, count: n)
    if n == 0 || m == 0 { return matchPost }
    let width = m + 1
    var dp = [Int32](repeating: 0, count: (n + 1) * width)
    var i = n - 1
    while i >= 0 {
      var j = m - 1
      let rowOffset = i * width
      let nextRowOffset = (i + 1) * width
      while j >= 0 {
        if pre[i].key == post[j].key {
          dp[rowOffset + j] = dp[nextRowOffset + j + 1] + 1
        } else {
          dp[rowOffset + j] = max(dp[nextRowOffset + j], dp[rowOffset + j + 1])
        }
        j -= 1
      }
      i -= 1
    }
    var a = 0
    var b = 0
    while a < n && b < m {
      if pre[a].key == post[b].key {
        matchPost[a] = b
        a += 1
        b += 1
      } else if dp[(a + 1) * width + b] >= dp[a * width + b + 1] {
        a += 1
      } else {
        b += 1
      }
    }
    return matchPost
  }

  private static func tokenEnd(_ chars: [Character], _ e: Int) -> Int {
    var p = e
    while p < chars.count {
      if boundTrailingSymbols.contains(chars[p]) {
        p += 1
        continue
      }
      if chars[p] == "-" || chars[p] == "\u{2011}", p + 1 < chars.count, isWordChar(chars[p + 1]) {
        p += 1
        while p < chars.count, isWordChar(chars[p]) { p += 1 }
        continue
      }
      break
    }
    return p
  }

  private static func sentenceSpans(_ chars: [Character]) -> [(lo: Int, hi: Int)] {
    var spans: [(lo: Int, hi: Int)] = []
    var lo = 0
    var i = 0
    let n = chars.count
    while i < n {
      if isEnder(chars[i]) {
        let dotGuarded =
          chars[i] == "." && i > 0 && i + 1 < n && isWordChar(chars[i - 1])
          && isWordChar(chars[i + 1])
        if !dotGuarded {
          var j = i + 1
          while j < n, isEnder(chars[j]) { j += 1 }
          spans.append((lo, j))
          lo = j
          i = j
          continue
        }
      }
      i += 1
    }
    if lo < n { spans.append((lo, n)) }
    return spans
  }
}
