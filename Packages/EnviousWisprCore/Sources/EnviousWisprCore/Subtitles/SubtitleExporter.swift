import Foundation
import UniformTypeIdentifiers

/// Supported subtitle container formats.
public enum SubtitleFormat: String, Sendable, Equatable, CaseIterable {
  case srt
  case vtt

  public var fileExtension: String { rawValue }

  public var displayName: String {
    switch self {
    case .srt: "SRT"
    case .vtt: "WebVTT"
    }
  }
}

/// A timed piece of transcribed speech in milliseconds.
public struct SubtitleSegment: Sendable, Equatable {
  public let startMs: Int
  public let endMs: Int
  public let text: String

  public init(startMs: Int, endMs: Int, text: String) {
    self.startMs = startMs
    self.endMs = endMs
    self.text = text
  }
}

/// A single formatted subtitle cue ready for container serialization.
public struct SubtitleCue: Sendable, Equatable {
  public let startMs: Int
  public let endMs: Int
  public let lines: [String]

  public init(startMs: Int, endMs: Int, lines: [String]) {
    self.startMs = startMs
    self.endMs = endMs
    self.lines = lines
  }
}

/// Serialized subtitle output and generated cues from one export run.
public struct SubtitleExportResult: Sendable, Equatable {
  public let format: SubtitleFormat
  public let cues: [SubtitleCue]
  public let text: String
  public let data: Data
}

/// Typed refusal reasons when timed segments cannot safely produce synchronized subtitles.
public enum SubtitleUnavailableReason: Error, Sendable, Equatable {
  case emptyText
  case invalidTiming
}

/// Pure subtitle wrapping, overlap-repair, and SRT/WebVTT serialization engine.
public enum SubtitleExporter {
  public static let maxLineGraphemes = 42
  public static let maxCJKLineGraphemes = 20
  public static let maxLinesPerCue = 2

  private static let knownStrippedExtensions: Set<String> = [
    "aac", "aif", "aiff", "alac", "avi", "caf", "flac", "m2ts", "m4a", "m4v", "mkv", "mov",
    "mp3", "mp4", "mpeg", "mpg", "mts", "ogg", "opus", "srt", "ts", "txt", "vtt", "wav",
    "webm", "wma",
  ]

  /// Strips trailing media or subtitle extensions (for example `interview.m4a` -> `interview`)
  /// so file export suggests `interview.srt` rather than `interview.m4a.srt`.
  public static func defaultFileStem(for name: String?, fallback: String = "Transcript") -> String {
    let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    let safeFallback = trimmedFallback.isEmpty ? "Transcript" : trimmedFallback
    guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return safeFallback
    }
    var current = raw
    while true {
      let ext = (current as NSString).pathExtension.lowercased()
      guard !ext.isEmpty else { break }
      let isMediaOrTranscript =
        knownStrippedExtensions.contains(ext)
        || (UTType(filenameExtension: ext)?.conforms(to: .audiovisualContent) == true)
      guard isMediaOrTranscript else { break }
      let stripped = (current as NSString).deletingPathExtension
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !stripped.isEmpty else { break }
      current = stripped
    }
    return current.isEmpty ? safeFallback : current
  }

  /// Formats `segments` into `.srt` or `.vtt`, enforcing wrapped lines and monotonic timing.
  public static func export(
    segments: [SubtitleSegment],
    format: SubtitleFormat,
    mediaDurationMs: Int? = nil
  ) -> Result<SubtitleExportResult, SubtitleUnavailableReason> {
    if let mediaDurationMs, mediaDurationMs <= 0 {
      return .failure(.invalidTiming)
    }

    var sanitized: [(index: Int, startMs: Int, endMs: Int, text: String)] = []
    sanitized.reserveCapacity(segments.count)
    for (index, segment) in segments.enumerated() {
      let cleaned = sanitizeSegmentText(segment.text)
      guard !cleaned.isEmpty else { continue }
      guard segment.startMs >= 0, segment.endMs > segment.startMs else {
        return .failure(.invalidTiming)
      }
      sanitized.append(
        (index: index, startMs: segment.startMs, endMs: segment.endMs, text: cleaned))
    }

    guard !sanitized.isEmpty else {
      return .failure(.emptyText)
    }

    // Repair out-of-order or overlapping intervals into strictly monotonic non-overlapping spans.
    sanitized.sort { lhs, rhs in
      if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
      if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
      return lhs.index < rhs.index
    }

    var repaired: [(startMs: Int, endMs: Int, text: String)] = []
    repaired.reserveCapacity(sanitized.count)

    for entry in sanitized {
      var startMs = entry.startMs
      var endMs = entry.endMs

      if let mediaDurationMs {
        if startMs >= mediaDurationMs {
          if let lastIdx = repaired.indices.last {
            repaired[lastIdx].text += " " + entry.text
          } else {
            return .failure(.invalidTiming)
          }
          continue
        }
        endMs = min(endMs, mediaDurationMs)
        endMs = max(endMs, startMs + 1)
      }

      if let lastIdx = repaired.indices.last {
        let prev = repaired[lastIdx]
        if startMs < prev.endMs {
          if startMs > prev.startMs {
            repaired[lastIdx].endMs = startMs
          } else {
            startMs = prev.endMs
            if let mediaDurationMs, startMs >= mediaDurationMs {
              repaired[lastIdx].text += " " + entry.text
              continue
            }
            endMs = max(endMs, startMs + 1)
            if let mediaDurationMs {
              endMs = min(endMs, mediaDurationMs)
              guard endMs > startMs else {
                repaired[lastIdx].text += " " + entry.text
                continue
              }
            }
          }
        }
      }

      repaired.append((startMs: startMs, endMs: endMs, text: entry.text))
    }

    var cues: [SubtitleCue] = []
    cues.reserveCapacity(repaired.count)

    for item in repaired {
      let pages = wrapIntoPages(item.text)
      guard !pages.isEmpty else { continue }
      let totalDuration = item.endMs - item.startMs
      guard totalDuration >= pages.count else {
        return .failure(.invalidTiming)
      }

      if pages.count == 1 {
        cues.append(SubtitleCue(startMs: item.startMs, endMs: item.endMs, lines: pages[0]))
        continue
      }

      let weights = pages.map { max(1, $0.joined(separator: " ").count) }
      let totalWeight = max(1, weights.reduce(0, +))
      var cursor = item.startMs
      var accumulatedWeight = 0
      for (pageIdx, pageLines) in pages.enumerated() {
        let cueStart = cursor
        let cueEnd: Int
        if pageIdx == pages.count - 1 {
          cueEnd = item.endMs
        } else {
          accumulatedWeight += weights[pageIdx]
          let remainingPages = pages.count - 1 - pageIdx
          let proportionalEnd = item.startMs + (totalDuration * accumulatedWeight) / totalWeight
          cueEnd = max(cueStart + 1, min(item.endMs - remainingPages, proportionalEnd))
        }
        guard cueEnd > cueStart else { return .failure(.invalidTiming) }
        cues.append(SubtitleCue(startMs: cueStart, endMs: cueEnd, lines: pageLines))
        cursor = cueEnd
      }
    }

    guard !cues.isEmpty else {
      return .failure(.emptyText)
    }

    let rendered = serialize(cues: cues, format: format)
    return .success(
      SubtitleExportResult(
        format: format,
        cues: cues,
        text: rendered,
        data: Data(rendered.utf8)
      )
    )
  }

  // MARK: - Wrapping & Sanitization

  private static func sanitizeSegmentText(_ raw: String) -> String {
    let singleLine =
      raw
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "-->", with: "- ->")
    return singleLine.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static func maxLineLimit(forSpeech speech: String) -> Int {
    var cjkCount = 0
    var nonWSCount = 0
    for ch in speech {
      if ch.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) {
        continue
      }
      nonWSCount += 1
      if ch.unicodeScalars.contains(where: isCJK) { cjkCount += 1 }
    }
    guard nonWSCount > 0 else { return maxLineGraphemes }
    return cjkCount * 2 >= nonWSCount ? maxCJKLineGraphemes : maxLineGraphemes
  }

  private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
    let v = scalar.value
    return (0x4E00...0x9FFF).contains(v)
      || (0x3400...0x4DBF).contains(v)
      || (0x3040...0x309F).contains(v)
      || (0x30A0...0x30FF).contains(v)
      || (0xAC00...0xD7AF).contains(v)
      || (0xF900...0xFAFF).contains(v)
      || (0x20000...0x2FA1F).contains(v)
  }

  private static let noLineStartPunctuation: Set<Character> = [
    "。", "？", "！", "、", "，", "；", "：", ".", ",", "?", "!", ";", ":",
    "”", "’", "）", "】", "》", "」", "』", ")", "]", "}",
  ]

  private static func isSpaceFreeScriptCharacter(_ ch: Character) -> Bool {
    ch.unicodeScalars.contains { scalar in
      if isCJK(scalar) { return true }
      let v = scalar.value
      return (0x0E00...0x0EFF).contains(v)
        || (0x1000...0x109F).contains(v)
        || (0x1780...0x17FF).contains(v)
    }
  }

  private static func wrapIntoPages(_ speech: String) -> [[String]] {
    let trimmed = speech.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return [] }
    let limit = maxLineLimit(forSpeech: trimmed)
    if let singleCue = wrapTwoLines(trimmed, limit: limit) {
      return [singleCue]
    }
    let lines = wrapUnboundedLines(Array(trimmed), limit: limit)
    guard !lines.isEmpty else { return [] }
    var pages: [[String]] = []
    var idx = 0
    while idx < lines.count {
      let end = min(lines.count, idx + maxLinesPerCue)
      pages.append(Array(lines[idx..<end]))
      idx = end
    }
    return pages
  }

  private static func wrapTwoLines(_ speech: String, limit: Int) -> [String]? {
    let graphemes = Array(speech)
    if graphemes.count <= limit { return [speech] }
    let singleUnbrokenWord = !speech.contains(" ")
    guard
      let split = bestTwoLineSplit(
        graphemes: graphemes, limit: limit, allowCharacterBreak: singleUnbrokenWord)
    else { return nil }
    let l1 = String(graphemes[..<split.leftEnd]).trimmingCharacters(in: .whitespaces)
    let l2 = String(graphemes[split.rightStart...]).trimmingCharacters(in: .whitespaces)
    guard !l1.isEmpty, !l2.isEmpty, l1.count <= limit, l2.count <= limit else { return nil }
    return [l1, l2]
  }

  private static func wrapUnboundedLines(_ graphemes: [Character], limit: Int) -> [String] {
    var remaining = graphemes
    var lines: [String] = []
    while !remaining.isEmpty {
      let (line, rest) = sliceGraphemesForLine(remaining, budget: limit)
      if !line.isEmpty {
        lines.append(line)
      }
      remaining = rest
    }
    return lines
  }

  private static func sliceGraphemesForLine(
    _ graphemes: [Character], budget: Int
  ) -> (line: String, remaining: [Character]) {
    let safeBudget = max(1, budget)
    if graphemes.count <= safeBudget {
      return (String(graphemes).trimmingCharacters(in: .whitespaces), [])
    }
    var cut = safeBudget
    for idx in stride(from: safeBudget, to: 0, by: -1) {
      if graphemes[idx] == " " || graphemes[idx - 1] == " " {
        cut = idx
        break
      }
    }
    if cut == safeBudget {
      for idx in stride(from: safeBudget, to: 0, by: -1) {
        let prevCh = graphemes[idx - 1]
        let nextCh = graphemes[idx]
        if prevCh != " ", nextCh != " ",
          isSpaceFreeScriptCharacter(prevCh) || isSpaceFreeScriptCharacter(nextCh),
          !noLineStartPunctuation.contains(nextCh)
        {
          cut = idx
          break
        }
      }
    }
    var trimmedCut = cut
    while trimmedCut > 0 && graphemes[trimmedCut - 1] == " " {
      trimmedCut -= 1
    }
    if trimmedCut == 0 {
      trimmedCut = min(safeBudget, graphemes.count)
    }
    let line = String(graphemes[..<trimmedCut]).trimmingCharacters(in: .whitespaces)
    let rest = Array(graphemes[trimmedCut...].drop(while: { $0 == " " }))
    return (line, rest)
  }

  private static func bestTwoLineSplit(
    graphemes: [Character], limit: Int, allowCharacterBreak: Bool
  ) -> (leftEnd: Int, rightStart: Int)? {
    let total = graphemes.count
    let lo = max(1, total - limit)
    let hi = min(limit, total - 1)
    guard lo <= hi else { return nil }

    let midpoint = total / 2
    var bestScore = Int.max
    var best: (Int, Int)?

    for idx in lo...hi where graphemes[idx] == " " || graphemes[idx - 1] == " " {
      let leftEnd = graphemes[idx - 1] == " " ? idx - 1 : idx
      let rightStart = graphemes[idx] == " " ? idx + 1 : idx
      guard leftEnd <= limit, (total - rightStart) <= limit else { continue }
      let prevCh = leftEnd > 0 ? graphemes[leftEnd - 1] : " "
      var penalty = abs(leftEnd - midpoint)
      if ".?!…。？！".contains(prevCh) {
        penalty -= 100
      } else if ",;:、，；".contains(prevCh) {
        penalty -= 40
      }
      if penalty < bestScore {
        bestScore = penalty
        best = (leftEnd, rightStart)
      }
    }
    if let best { return best }

    var bestScriptScore = Int.max
    var bestScriptIdx: Int?
    for idx in lo...hi {
      let prevCh = graphemes[idx - 1]
      let nextCh = graphemes[idx]
      guard prevCh != " ", nextCh != " ",
        isSpaceFreeScriptCharacter(prevCh) || isSpaceFreeScriptCharacter(nextCh)
      else { continue }
      var penalty = abs(idx - midpoint)
      if noLineStartPunctuation.contains(nextCh) {
        penalty += 500
      }
      if ".?!…。？！".contains(prevCh) {
        penalty -= 100
      } else if ",;:、，；".contains(prevCh) {
        penalty -= 40
      }
      if penalty < bestScriptScore {
        bestScriptScore = penalty
        bestScriptIdx = idx
      }
    }
    if let bestScriptIdx {
      return (bestScriptIdx, bestScriptIdx)
    }

    guard allowCharacterBreak else { return nil }
    let balanced = min(hi, max(lo, midpoint))
    return (balanced, balanced)
  }

  // MARK: - Container Serialization

  private static func serialize(cues: [SubtitleCue], format: SubtitleFormat) -> String {
    var blocks: [String] = []
    blocks.reserveCapacity(cues.count)
    for (idx, cue) in cues.enumerated() {
      let number = "\(idx + 1)"
      let startStr = formatTimestamp(cue.startMs, format: format)
      let endStr = formatTimestamp(cue.endMs, format: format)
      let timing = "\(startStr) --> \(endStr)"
      let escapedLines = cue.lines.map { line -> String in
        let safe = sanitizePayloadLine(line)
        return format == .vtt ? escapeWebVTT(safe) : escapeSRT(safe)
      }
      let payload = escapedLines.joined(separator: "\n")
      blocks.append("\(number)\n\(timing)\n\(payload)")
    }
    let body = blocks.joined(separator: "\n\n") + "\n"
    switch format {
    case .srt: return body
    case .vtt: return "WEBVTT\n\n" + body
    }
  }

  private static func formatTimestamp(_ ms: Int, format: SubtitleFormat) -> String {
    let clamped = max(0, ms)
    let millis = clamped % 1000
    let totalSeconds = clamped / 1000
    let secs = totalSeconds % 60
    let mins = (totalSeconds / 60) % 60
    let hours = totalSeconds / 3600
    let sep = format == .srt ? "," : "."
    return String(format: "%02d:%02d:%02d%@%03d", hours, mins, secs, sep, millis)
  }

  private static func sanitizePayloadLine(_ line: String) -> String {
    line
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "-->", with: "- ->")
  }

  private static func escapeWebVTT(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  private static func escapeSRT(_ text: String) -> String {
    text
      .replacingOccurrences(of: "<", with: "<\u{200B}")
      .replacingOccurrences(of: "{", with: "{\u{200B}")
  }
}
