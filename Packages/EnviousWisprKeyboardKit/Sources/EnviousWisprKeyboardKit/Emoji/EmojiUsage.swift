import UIKit

/// The emoji picked since the keyboard loaded, most used first, and the skin tone last picked for
/// each. Held in memory only: it goes with the keyboard's process, and nothing is written.
@MainActor
final class EmojiUsage {
  /// Base emoji to how often it was picked, and when it last was (a running count).
  private var uses: [String: (count: Int, last: Int)] = [:]
  private var picks = 0
  /// Base emoji to the skin tone picked for it: 1 (light) to 5 (dark).
  private var tones: [String: Int] = [:]

  /// `base` (the emoji without a skin tone) was picked.
  func record(_ base: String) {
    picks += 1
    uses[base] = ((uses[base]?.count ?? 0) + 1, picks)
  }

  /// The emoji used, most used first and the latest first among equals, with scores scaled so the
  /// first is 1.
  func ranked(limit: Int = 40) -> [(emoji: String, score: Float)] {
    let sorted = uses.sorted { ($0.value.count, $0.value.last) > ($1.value.count, $1.value.last) }
      .prefix(limit)
    guard let top = sorted.first?.value.count else { return [] }
    return sorted.map { ($0.key, Float($0.value.count) / Float(top)) }
  }

  /// 0 for the default yellow, else 1 (light) to 5 (dark).
  func tone(for base: String) -> Int {
    tones[base] ?? 0
  }

  func setTone(_ tone: Int, for base: String) {
    tones[base] = tone == 0 ? nil : tone
  }
}
