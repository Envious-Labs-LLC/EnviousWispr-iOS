import Foundation

/// The language button beside "Listening", on the keyboard and on the Dictate card: what is being
/// heard now, and what a tap turns it into.
public struct LanguageSwitch: Equatable, Sendable {
  public let next: Locale
  /// The language's own name, with its region only when two of the person's share a name.
  public let title: String
  /// For VoiceOver, such as "Language: Spanish".
  public let spokenName: String

  /// Nil with one language, or when no other of theirs has its files on the iPhone.
  public init?(current: Locale, languages: [Locale], downloaded: Set<String>) {
    self.init(
      current: current,
      languages: languages,
      downloaded: downloaded,
      appLocale: .current
    )
  }

  package init?(
    current: Locale,
    languages: [Locale],
    downloaded: Set<String>,
    appLocale: Locale
  ) {
    guard languages.count > 1 else { return nil }
    let start = languages.firstIndex { $0.bcp47 == current.bcp47 } ?? -1
    let after = (1...languages.count).map { languages[(start + $0) % languages.count] }
    guard
      let next = after.first(where: {
        $0.bcp47 != current.bcp47 && downloaded.contains($0.bcp47)
      })
    else { return nil }
    self.next = next

    let code = current.language.languageCode?.identifier ?? current.bcp47
    let name = appLocale.localizedString(forLanguageCode: code) ?? code
    let ownName = current.localizedString(forLanguageCode: code)?.startingUppercase(current) ?? name
    let sharesName = languages.contains {
      $0.bcp47 != current.bcp47 && $0.language.languageCode == current.language.languageCode
    }
    let bundle = Self.localizedBundle(for: appLocale)
    if sharesName, let region = current.region?.identifier {
      title = "\(ownName) (\(region == "GB" ? "UK" : region))"
      let regionName = appLocale.localizedString(forRegionCode: region) ?? region
      spokenName = String(
        localized: "Language: \(name), \(regionName)",
        bundle: bundle,
        locale: appLocale
      )
    } else {
      title = ownName
      spokenName = String(
        localized: "Language: \(name)",
        bundle: bundle,
        locale: appLocale
      )
    }
  }

  private static func localizedBundle(for locale: Locale) -> Bundle {
    let candidates = [
      locale.identifier,
      locale.language.languageCode?.identifier,
    ].compactMap { $0 }
    for id in candidates {
      if let url = Bundle.module.url(forResource: id, withExtension: "lproj"),
        let lprojBundle = Bundle(url: url)
      {
        return lprojBundle
      }
    }
    return .module
  }
}

extension Locale {
  /// How two languages are told apart here, such as "es-ES".
  public var bcp47: String { identifier(.bcp47) }

  /// In the language of the app's words, such as "Spanish (Spain)".
  public var nameInApp: String {
    Locale.current.localizedString(forIdentifier: bcp47) ?? bcp47
  }

  /// As its speakers write it, such as "Español (España)".
  public var ownName: String {
    localizedString(forIdentifier: bcp47)?.startingUppercase(self) ?? nameInApp
  }
}

extension String {
  fileprivate func startingUppercase(_ locale: Locale) -> String {
    prefix(1).uppercased(with: locale) + dropFirst()
  }
}
