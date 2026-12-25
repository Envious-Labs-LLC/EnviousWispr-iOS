import Darwin
import Foundation

/// A sorted word list beside the typing model: `en.valid`, real words outside the model;
/// `en.names`, how often books write a word with a capital; `en.spellings`, words with capitals
/// of their own. One lowercase NFC spelling per line, alone or followed by a tab and a value,
/// sorted by its UTF-8 bytes, newline-terminated. The file is memory-mapped read-only, like the
/// word model, and searched in place by bisection: no copy and no set, so it costs only the
/// clean pages its lookups touch, which iOS can drop under pressure.
nonisolated final class SortedWordList: @unchecked Sendable {
  let byteCount: Int
  private let base: UnsafePointer<UInt8>

  init?(url: URL) {
    let fd = open(url.path, O_RDONLY)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_size > 0 else { return nil }
    let size = Int(info.st_size)
    guard let mapped = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), mapped != MAP_FAILED else {
      return nil
    }
    let bytes = UnsafePointer(mapped.assumingMemoryBound(to: UInt8.self))
    guard bytes[size - 1] == 10 else {
      munmap(mapped, size)
      return nil
    }
    base = bytes
    byteCount = size
  }

  deinit {
    munmap(UnsafeMutableRawPointer(mutating: base), byteCount)
  }

  /// Whether the list has `word` (lowercase NFC, as the builder writes them): one bisection over
  /// the mapped bytes, nothing allocated for a native string.
  func contains(_ word: String) -> Bool {
    line(of: word) != nil
  }

  /// The number after `word`'s tab (a `.names` percent), or nil when the
  /// list lacks the word or its line has none.
  func value(of word: String) -> Int? {
    guard let (end, next) = line(of: word), end < next else { return nil }
    var value = 0
    for i in (end + 1)..<next {
      let digit = Int(base[i]) - 48
      guard (0...9).contains(digit) else { return nil }
      value = value * 10 + digit
    }
    return value
  }

  /// The text after `word`'s tab (a `.spellings` spelling), or nil when the list lacks the word
  /// or its line has none.
  func text(of word: String) -> String? {
    guard let (end, next) = line(of: word), end < next else { return nil }
    return String(
      decoding: UnsafeBufferPointer(start: base + end + 1, count: next - end - 1), as: UTF8.self)
  }

  /// Where `word`'s line ends (its tab or newline) and where its newline is.
  private func line(of word: String) -> (end: Int, next: Int)? {
    var word = word
    return word.withUTF8 { key -> (Int, Int)? in
      guard !key.isEmpty else { return nil }
      var lo = 0
      var hi = byteCount
      while lo < hi {
        // The line holding the middle byte: back to its start, on to its tab or newline.
        var start = (lo + hi) / 2
        while start > lo, base[start - 1] != 10 { start -= 1 }
        var end = start
        while base[end] != 10, base[end] != 9 { end += 1 }
        var next = end
        while base[next] != 10 { next += 1 }
        var order = 0
        var k = 0
        while order == 0, k < key.count, start + k < end {
          order = Int(base[start + k]) - Int(key[k])
          k += 1
        }
        if order == 0 { order = (end - start) - key.count }
        if order == 0 { return (end, next) }
        if order < 0 { lo = next + 1 } else { hi = start }
      }
      return nil
    }
  }

  /// Words `UITextChecker` lacks, names with how often each is capitalised, and the spelling of
  /// words with their own capitals, from the package's resources, each mapped once per process.
  @MainActor static let valid = load("valid")
  @MainActor static let names = load("names")
  @MainActor static let spellings = load("spellings")

  private static func load(_ kind: String) -> SortedWordList? {
    Bundle.module.url(forResource: "en", withExtension: kind).flatMap { SortedWordList(url: $0) }
  }
}

/// The words the package brings itself: the typing model's and `en.valid`'s, which add to what
/// `UITextChecker` knows.
nonisolated struct BundledWords: Sendable {
  let model: TypingDecoderModel
  let list: SortedWordList

  /// Whether `word` is one, case-folded (the lists are lowercase) and with ’ read as '. The
  /// lookups allocate nothing; folding a word with a capital or a ’ copies it.
  func knows(_ word: String) -> Bool {
    guard !word.isEmpty else { return true }
    var lower = word.contains(where: \.isUppercase) ? word.lowercased() : word
    if lower.contains("\u{2019}") { lower = lower.replacingOccurrences(of: "\u{2019}", with: "'") }
    return model.index(of: lower) != nil || list.contains(lower)
  }
}

@MainActor
extension AutocorrectEngine {
  /// Gives the spelling dictionary the package's own words too.
  func useBundledWords(_ model: TypingDecoderModel?) {
    guard let system = checker as? SystemTextChecker else { return }
    system.bundledWords = model.flatMap { model in
      SortedWordList.valid.map { BundledWords(model: model, list: $0) }
    }
  }
}
