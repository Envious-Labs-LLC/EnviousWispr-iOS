import Foundation

/// Which language dictation listens in. The app writes it, the app and the keyboard read it, and
/// nothing else decides.
public struct SpeechChoice {
  /// How many languages a person can switch between. Apple lets a program keep five.
  public static let most = 3

  private static let languagesKey = "speech.languages"
  private static let currentKey = "speech.current"
  private static let choicesKey = "speech.choices"
  private static let iPhoneKey = "speech.iPhoneLanguage"

  private let defaults: UserDefaults
  private let preferred: Locale
  private let hasPerAppLanguageOverride: @Sendable () -> Bool
  private let globalPreferredLanguage: @Sendable () -> Locale?

  /// `preferred` is the iPhone's first language as this process sees it. Never `Locale.current`,
  /// which is the language of the app's own words: English on a Spanish iPhone.
  public init(
    defaults: UserDefaults,
    preferred: Locale = SpeechChoice.firstPreferred,
    hasPerAppLanguageOverride: @escaping @Sendable () -> Bool =
      SpeechChoice.defaultHasPerAppLanguageOverride,
    globalPreferredLanguage: @escaping @Sendable () -> Locale? =
      SpeechChoice.defaultGlobalPreferredLanguage
  ) {
    self.defaults = defaults
    self.preferred = preferred
    self.hasPerAppLanguageOverride = hasPerAppLanguageOverride
    self.globalPreferredLanguage = globalPreferredLanguage
  }

  /// The app and the keyboard share it through this App Group.
  public init(appGroup: String) {
    self.init(defaults: UserDefaults(suiteName: appGroup) ?? .standard)
  }

  public static var firstPreferred: Locale {
    Locale.preferredLocales.first ?? Locale(identifier: "en-US")
  }

  /// Detects a per-app UI language override via argument, app-persistent, or CFPreferences app
  /// domains without falling back to `NSGlobalDomain`.
  public static let defaultHasPerAppLanguageOverride: @Sendable () -> Bool = {
    if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"]
      != nil
    {
      return true
    }
    if let bundleID = Bundle.main.bundleIdentifier,
      UserDefaults.standard.persistentDomain(forName: bundleID)?["AppleLanguages"] != nil
    {
      return true
    }
    if CFPreferencesCopyValue(
      "AppleLanguages" as CFString,
      kCFPreferencesCurrentApplication,
      kCFPreferencesCurrentUser,
      kCFPreferencesAnyHost
    ) != nil {
      return true
    }
    return false
  }

  public static let defaultGlobalPreferredLanguage: @Sendable () -> Locale? = {
    guard
      let globalDomain = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain),
      let languages = globalDomain["AppleLanguages"] as? [String],
      let first = languages.first?.trimmingCharacters(in: .whitespacesAndNewlines),
      !first.isEmpty
    else {
      return nil
    }
    return Locale(identifier: first)
  }

  /// The iPhone's language as the app last saw it: a language set in Settings for the app alone
  /// may not reach the keyboard's process.
  public var iPhoneLanguage: Locale {
    defaults.string(forKey: Self.iPhoneKey).flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
      ?? preferred
  }

  /// Only the app writes this down.
  public func noteIPhoneLanguage() {
    if hasPerAppLanguageOverride() {
      if let existing = defaults.string(forKey: Self.iPhoneKey), !existing.isEmpty {
        return
      }
      if let global = globalPreferredLanguage() {
        defaults.set(global.bcp47, forKey: Self.iPhoneKey)
      }
      return
    }
    defaults.set(preferred.bcp47, forKey: Self.iPhoneKey)
  }

  /// What the person picked, in the order they picked it. Empty: the iPhone's language.
  public var languages: [Locale] {
    (defaults.stringArray(forKey: Self.languagesKey) ?? []).map(Locale.init(identifier:))
  }

  /// What can be listened in, as far as is known: what Apple says is on the iPhone and, until it
  /// has answered, each language the person picked, so that nothing waits for it. If such files
  /// are gone, the recording is kept and says so.
  public func usable(_ downloaded: Set<String>, answered: Bool) -> Set<String> {
    answered ? downloaded : downloaded.union(languages.map(\.bcp47))
  }

  /// What the next recording is heard as.
  public var current: Locale {
    let languages = languages
    let chosen = defaults.string(forKey: Self.currentKey)
    return languages.first { $0.bcp47 == chosen } ?? languages.first ?? iPhoneLanguage
  }

  /// How many times a language has been chosen, in the app and on the keyboard alike.
  public var choices: Int { defaults.integer(forKey: Self.choicesKey) }

  /// A language was just chosen. Returns the number of this choice.
  @discardableResult public func countChoice() -> Int {
    let number = choices + 1
    defaults.set(number, forKey: Self.choicesKey)
    return number
  }

  /// Listens in `locale` from now on, when there is room for it.
  public func use(_ locale: Locale, beside iPhone: Locale? = nil) {
    guard add(locale, beside: iPhone) else { return }
    defaults.set(locale.bcp47, forKey: Self.currentKey)
    countChoice()
  }

  /// Keeps `locale` among the person's languages without listening in it. The first time,
  /// `iPhone`, the language in use so far, stays beside it, so that the two can be switched
  /// between. False when there is no room.
  @discardableResult public func add(_ locale: Locale, beside iPhone: Locale? = nil) -> Bool {
    var languages = languages
    if languages.isEmpty, let iPhone, iPhone.bcp47 != locale.bcp47 { languages = [iPhone] }
    if !languages.contains(where: { $0.bcp47 == locale.bcp47 }) {
      guard languages.count < Self.most else { return false }
      languages.append(locale)
    }
    save(languages)
    return true
  }

  /// Puts `new` in the place of `old`, and listens in it when `old` was the one in use.
  public func replace(_ old: Locale, with new: Locale) {
    let isInUse = current.bcp47 == old.bcp47
    var languages = languages
    guard let place = languages.firstIndex(where: { $0.bcp47 == old.bcp47 }),
      !languages.contains(where: { $0.bcp47 == new.bcp47 })
    else { return }
    languages[place] = new
    save(languages)
    if isInUse { defaults.set(new.bcp47, forKey: Self.currentKey) }
  }

  public func remove(_ locale: Locale, iPhone: Locale?) {
    save(languages.filter { $0.bcp47 != locale.bcp47 })
    if let iPhone { follow(iPhone) }
  }

  /// With nothing but the iPhone's language left, it follows the iPhone again.
  public func follow(_ iPhone: Locale) {
    if languages.map(\.bcp47) == [iPhone.bcp47] { save([]) }
  }

  private func save(_ languages: [Locale]) {
    defaults.set(languages.map(\.bcp47), forKey: Self.languagesKey)
    // A language that was taken out must not come back as the one in use when it is added again.
    let chosen = defaults.string(forKey: Self.currentKey)
    if !languages.contains(where: { $0.bcp47 == chosen }) {
      defaults.removeObject(forKey: Self.currentKey)
    }
  }
}
