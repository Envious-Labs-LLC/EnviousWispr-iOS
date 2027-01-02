import Foundation
import Synchronization

extension InverseTextNormalizer {

  /// The language route's text execution (#1677): what runs on a take whose language HAS a vetted
  /// rule set.
  ///
  /// The language-neutral subset runs first; then each of the language's passes (number style,
  /// phone, clock, hour-first clock) runs on a FRESH snapshot of the previous stage's output, and
  /// the shared editor applies its edits or refuses the whole set. A pass that is unavailable or
  /// whose edits the editor refuses leaves its input unchanged, so a failure never costs the
  /// neutral result or an earlier pass's edits.
  ///
  /// **Never calls the English `normalize`.** English number words collide with other languages
  /// (`ten` is a Polish demonstrative, German `am` is not the meridiem; #2763), so this entry must
  /// not reach the English lexicon.
  ///
  /// Takes the immutable rule-set SNAPSHOT, not a language code: nothing here rereads a registry.
  /// `homeRegion` is the device's region (ISO 3166), read by the caller; it decides how a domestic
  /// telephone number is grouped and nothing else.
  package func normalize(
    _ text: String, language ruleSet: LanguageRuleSet,
    homeRegion: String? = Locale.current.region?.identifier,
    savedAddresses: Set<String> = []
  ) -> String {
    var output = neutralSubset(
      text, savedAddresses: savedAddresses, german: ruleSet.baseCode == "de")
    guard let passes = LanguagePassCatalog.passes(for: ruleSet.baseCode) else { return output }
    if let style = passes.numberStyle {
      let snapshot = LanguageTextSnapshot(output)
      if case .applied(let applied) = LanguageTextEditor.apply(
        style.propose(in: snapshot), to: snapshot)
      {
        output = applied
      }
    }
    if let phone = passes.phone {
      let snapshot = LanguageTextSnapshot(output)
      if case .ran(let run) = phone.propose(in: snapshot, homeRegion: homeRegion),
        case .applied(let applied) = LanguageTextEditor.apply(run.edits, to: snapshot)
      {
        output = applied
      }
    }
    if let clock = passes.clock {
      let snapshot = LanguageTextSnapshot(output)
      if case .ran(let run) = clock.propose(in: snapshot),
        case .applied(let applied) = LanguageTextEditor.apply(run.edits, to: snapshot)
      {
        output = applied
      }
    }
    if let hourFirstClock = passes.hourFirstClock {
      let snapshot = LanguageTextSnapshot(output)
      if case .ran(let edits) = hourFirstClock.propose(in: snapshot),
        case .applied(let applied) = LanguageTextEditor.apply(edits, to: snapshot)
      {
        output = applied
      }
    }
    return output
  }
}

/// Single source of truth for non-English pass registration and lazy per-language construction.
/// `LanguageRuleRegistry.production` reads `registeredLanguageCodes` from `passFactories`, and
/// `passes(for:)` invokes and caches each language's factory lazily under `Mutex` so unused
/// languages and English allocate 0 bytes. `forgetCache()` clears built passes immediately.
///
/// German runs number style, phone and clock; French, Spanish, Italian and Portuguese run the
/// signed phone path and the hour-first clock pass; Dutch runs the signed phone path and the
/// minute-first clock pass with its own number grammar; Polish, Swedish and Ukrainian run the
/// signed phone path. The ordinal pass is omitted: its month, fixed-phrase and name data are
/// pending.
enum LanguagePassCatalog {

  struct Passes: Sendable {
    let numberStyle: LanguageNumberStylePass?
    let phone: LanguagePhonePrefixPass?
    let clock: LanguageClockIdiomPass?
    let hourFirstClock: LanguageHourFirstClockPass?
  }

  private static let passFactories: [String: @Sendable () -> Passes?] = [
    "de": { buildGermanPasses() },
    "nl": { buildSignedPhoneAndClockPasses(for: "nl") },
    "fr": { buildSignedPhoneAndClockPasses(for: "fr") },
    "es": { buildSignedPhoneAndClockPasses(for: "es") },
    "it": { buildSignedPhoneAndClockPasses(for: "it") },
    "pt": { buildSignedPhoneAndClockPasses(for: "pt") },
    "pl": { buildSignedPhoneAndClockPasses(for: "pl") },
    "sv": { buildSignedPhoneAndClockPasses(for: "sv") },
    "uk": { buildSignedPhoneAndClockPasses(for: "uk") },
  ]

  static var registeredLanguageCodes: Dictionary<String, @Sendable () -> Passes?>.Keys {
    passFactories.keys
  }

  private static let cache = Mutex<[String: Passes]>([:])

  static func passes(for baseCode: String) -> Passes? {
    if let cached = cache.withLock({ $0[baseCode] }) {
      return cached
    }
    guard let factory = passFactories[baseCode], let built = factory() else { return nil }
    return cache.withLock { table in
      if let existing = table[baseCode] {
        return existing
      }
      table[baseCode] = built
      return built
    }
  }

  package static func forgetCache() {
    cache.withLock { $0.removeAll() }
  }

  static var cachedLanguageCount: Int {
    cache.withLock { $0.count }
  }

  static func isCached(baseCode: String) -> Bool {
    cache.withLock { $0[baseCode] != nil }
  }

  private static func buildGermanPasses() -> Passes? {
    guard let grammar = try? LanguageNumberGrammar.german() else { return nil }
    return Passes(
      numberStyle: (try? LanguageNumberStyleRules.german()).map {
        LanguageNumberStylePass(rules: $0)
      },
      phone: (try? LanguagePhonePrefixRules.german()).map {
        LanguagePhonePrefixPass(grammar: grammar, rules: $0)
      },
      clock: (try? LanguageClockIdiomRules.forLanguage("de")).flatMap { $0 }.map {
        LanguageClockIdiomPass(grammar: grammar, rules: $0)
      },
      hourFirstClock: nil)
  }

  private static func buildSignedPhoneAndClockPasses(for baseCode: String) -> Passes? {
    // The language's number grammar, when it has one (Dutch), also lets the phone pass refuse a
    // spoken operand before the plus word ("een plus 31 ..." is a sum).
    let grammar = (try? LanguageNumberGrammar.forLanguage(baseCode)).flatMap { $0 }
    let phone = (try? LanguagePhonePrefixRules.signedOnly(language: baseCode)).map {
      LanguagePhonePrefixPass(grammar: grammar, rules: $0)
    }
    let hourFirstClock = LanguageHourFirstClockRules(language: baseCode).map {
      LanguageHourFirstClockPass(rules: $0)
    }
    var clock: LanguageClockIdiomPass?
    if let rules = (try? LanguageClockIdiomRules.forLanguage(baseCode)).flatMap({ $0 }),
      let grammar
    {
      clock = LanguageClockIdiomPass(grammar: grammar, rules: rules)
    }
    guard phone != nil || hourFirstClock != nil || clock != nil else { return nil }
    return Passes(
      numberStyle: nil, phone: phone, clock: clock, hourFirstClock: hourFirstClock)
  }
}
