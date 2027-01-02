import Foundation
import UIKit

/// The emoji picked, most used first, and the skin tone last picked for each. RAM-only when
/// `storageURL` is nil (unit tests); persisted lazily to `storageURL` inside the keyboard
/// extension's own Application Support directory so it works even with Allow Full Access off.
@MainActor
final class EmojiUsage {
  static let maxUses = 60
  static let maxTones = 120

  private struct Snapshot: Codable {
    struct UseEntry: Codable {
      let c: Int
      let l: Int
    }

    struct ToneEntry: Codable {
      let e: String
      let t: Int
    }

    let version: Int
    let uses: [String: UseEntry]
    let tones: [ToneEntry]
  }

  private let storageURL: URL?
  private var hasLoaded: Bool

  /// Base emoji to how often it was picked, and when it last was (a running count).
  private var uses: [String: (count: Int, last: Int)] = [:]
  private var picks = 0
  /// Base emoji to the skin tone picked for it: 1 (light) to 5 (dark), plus LRU order.
  private var tones: [String: Int] = [:]
  private var toneOrder: [String] = []

  private var isDirty = false
  private var pendingWrite: DispatchWorkItem?
  var writeDebounceInterval: TimeInterval = 0.25

  init(storageURL: URL? = nil) {
    self.storageURL = storageURL
    self.hasLoaded = (storageURL == nil)
  }

  isolated deinit {
    pendingWrite?.cancel()
    pendingWrite = nil
    if isDirty, let storageURL {
      isDirty = false
      writeSnapshot(to: storageURL)
    }
  }

  /// `base` (the emoji without a skin tone) was picked.
  func record(_ base: String) {
    loadIfNeeded()
    guard !base.isEmpty else { return }
    picks += 1
    uses[base] = ((uses[base]?.count ?? 0) + 1, picks)
    if uses.count > Self.maxUses,
      let victim = uses.keys
        .filter({ $0 != base })
        .min(by: {
          let lhs = uses[$0]!
          let rhs = uses[$1]!
          return (lhs.count, lhs.last) < (rhs.count, rhs.last)
        })
    {
      uses.removeValue(forKey: victim)
    }
    scheduleWrite()
  }

  /// The emoji used, most used first and the latest first among equals, with scores scaled so the
  /// first is 1.
  func ranked(limit: Int = 40) -> [(emoji: String, score: Float)] {
    loadIfNeeded()
    let sorted = uses.sorted { ($0.value.count, $0.value.last) > ($1.value.count, $1.value.last) }
      .prefix(limit)
    guard let top = sorted.first?.value.count else { return [] }
    return sorted.map { ($0.key, Float($0.value.count) / Float(top)) }
  }

  /// 0 for the default yellow, else 1 (light) to 5 (dark).
  func tone(for base: String) -> Int {
    loadIfNeeded()
    return tones[base] ?? 0
  }

  func setTone(_ tone: Int, for base: String) {
    loadIfNeeded()
    guard !base.isEmpty, (0...5).contains(tone) else {
      return
    }
    if tone == 0 {
      guard tones.removeValue(forKey: base) != nil else { return }
      toneOrder.removeAll { $0 == base }
      scheduleWrite()
      return
    }
    tones[base] = tone
    toneOrder.removeAll { $0 == base }
    toneOrder.append(base)
    while tones.count > Self.maxTones, !toneOrder.isEmpty {
      let oldest = toneOrder.removeFirst()
      if oldest != base {
        tones.removeValue(forKey: oldest)
      }
    }
    scheduleWrite()
  }

  /// Flushes any pending coalesced write synchronously to disk.
  func flush() {
    pendingWrite?.cancel()
    pendingWrite = nil
    guard isDirty, let storageURL else { return }
    isDirty = false
    writeSnapshot(to: storageURL)
  }

  private func loadIfNeeded() {
    guard !hasLoaded else { return }
    hasLoaded = true
    guard let storageURL else { return }
    guard let data = try? Data(contentsOf: storageURL) else { return }
    guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
      snapshot.version == 1
    else {
      uses = [:]
      tones = [:]
      toneOrder = []
      picks = 0
      return
    }

    let validUses = snapshot.uses.filter { key, value in
      !key.isEmpty && value.c > 0 && value.l > 0
    }
    let cappedUses = validUses.sorted {
      ($0.value.c, $0.value.l) > ($1.value.c, $1.value.l)
    }.prefix(Self.maxUses)
    uses = Dictionary(
      uniqueKeysWithValues: cappedUses.map { ($0.key, ($0.value.c, $0.value.l)) })
    picks = uses.values.map(\.last).max() ?? 0

    var orderedTones: [String] = []
    var toneMap: [String: Int] = [:]
    for entry in snapshot.tones {
      guard !entry.e.isEmpty, (1...5).contains(entry.t) else { continue }
      if toneMap[entry.e] != nil {
        orderedTones.removeAll { $0 == entry.e }
      }
      toneMap[entry.e] = entry.t
      orderedTones.append(entry.e)
    }
    if orderedTones.count > Self.maxTones {
      let overflow = orderedTones.count - Self.maxTones
      for dropped in orderedTones.prefix(overflow) {
        toneMap.removeValue(forKey: dropped)
      }
      orderedTones.removeFirst(overflow)
    }
    tones = toneMap
    toneOrder = orderedTones
  }

  private func scheduleWrite() {
    guard storageURL != nil else { return }
    isDirty = true
    pendingWrite?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.flush()
    }
    pendingWrite = work
    DispatchQueue.main.asyncAfter(deadline: .now() + writeDebounceInterval, execute: work)
  }

  private func writeSnapshot(to url: URL) {
    let encodedUses = uses.mapValues { Snapshot.UseEntry(c: $0.count, l: $0.last) }
    let encodedTones = toneOrder.compactMap { emoji in
      tones[emoji].map { Snapshot.ToneEntry(e: emoji, t: $0) }
    }
    let snapshot = Snapshot(version: 1, uses: encodedUses, tones: encodedTones)
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    let directory = url.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}
