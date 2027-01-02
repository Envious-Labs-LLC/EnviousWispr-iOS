import Foundation

/// Strictly non-PII setup metadata included in support emails and copied diagnostics.
/// Never stores or accepts dictated text, polished text, audio, API keys, dictionary words,
/// snippets, history, or filenames.
public struct SupportDiagnostics: Equatable, Sendable {
  public enum MicrophoneStatus: Equatable, Sendable {
    case allowed
    case notAsked
    case denied
    case unknown

    public var label: String {
      switch self {
      case .allowed: "Allowed"
      case .notAsked: "Not asked"
      case .denied: "Denied"
      case .unknown: "Unknown"
      }
    }
  }

  public enum PolishRoute: Equatable, Sendable {
    case off(eg1Waiting: Bool = false)
    case offSavedKey(eg1Waiting: Bool = false)
    case offKeychainUnavailable(eg1Waiting: Bool = false)
    case onDeviceEG1(isReady: Bool)
    case cloud(
      provider: CloudPolishProvider,
      keyPresence: KeyPresence?,
      isSetupComplete: Bool,
      eg1Waiting: Bool = false
    )

    public var label: String {
      switch self {
      case .off(let eg1Waiting):
        return eg1Waiting ? "On-device (EG-1, preparing)" : "Off"
      case .offSavedKey(let eg1Waiting):
        return eg1Waiting ? "Off (key saved; EG-1 preparing)" : "Off (key saved)"
      case .offKeychainUnavailable(let eg1Waiting):
        return eg1Waiting
          ? "Off (Keychain unavailable; EG-1 preparing)" : "Off (Keychain unavailable)"
      case .onDeviceEG1(let isReady):
        return isReady ? "On-device (EG-1)" : "On-device (EG-1, preparing)"
      case .cloud(let provider, let keyPresence, let isSetupComplete, let eg1Waiting):
        let name = provider.supportDisplayName
        let base: String
        switch keyPresence {
        case nil:
          base = "Cloud (\(name), checking key)"
        case .unreadable:
          base = "Cloud (\(name), Keychain unavailable)"
        case .absent:
          if !provider.requiresAPIKey {
            base = isSetupComplete ? "Cloud (\(name))" : "Cloud (\(name), setup incomplete)"
          } else {
            base = "Cloud (\(name), no key)"
          }
        case .present:
          base = isSetupComplete ? "Cloud (\(name))" : "Cloud (\(name), setup incomplete)"
        }
        guard eg1Waiting else { return base }
        if base == "Cloud (\(name))" {
          return "Cloud (\(name); EG-1 preparing)"
        }
        return base.replacingOccurrences(of: ")", with: "; EG-1 preparing)")
      }
    }
  }

  public let appVersion: String
  public let appBuild: String
  public let iosVersion: String
  public let deviceModel: String
  public let microphonePermission: MicrophoneStatus
  public let keyboardUsedBefore: Bool
  public let speechLanguageCode: String
  public let polishRoute: PolishRoute
  public let autoStopDelay: SilenceStopDelay
  public let eg1KeyboardCrashCount: Int

  public init(
    appVersion: String,
    appBuild: String,
    iosVersion: String,
    deviceModel: String,
    microphonePermission: MicrophoneStatus,
    keyboardUsedBefore: Bool,
    speechLanguageCode: String,
    polishRoute: PolishRoute,
    autoStopDelay: SilenceStopDelay,
    eg1KeyboardCrashCount: Int = 0
  ) {
    self.appVersion = Self.sanitizeToken(appVersion)
    self.appBuild = Self.sanitizeToken(appBuild)
    self.iosVersion = Self.sanitizeToken(iosVersion, fallback: "Unknown")
    self.deviceModel = Self.sanitizeToken(deviceModel, fallback: "Unknown")
    self.microphonePermission = microphonePermission
    self.keyboardUsedBefore = keyboardUsedBefore
    self.speechLanguageCode = Self.sanitizeLanguageCode(speechLanguageCode)
    self.polishRoute = polishRoute
    self.autoStopDelay = autoStopDelay
    self.eg1KeyboardCrashCount = max(0, eg1KeyboardCrashCount)
  }

  public var versionDisplay: String {
    switch (appVersion.isEmpty, appBuild.isEmpty) {
    case (false, false): "\(appVersion) (\(appBuild))"
    case (false, true): appVersion
    case (true, false): appBuild
    case (true, true): "Unknown"
    }
  }

  public var autoStopLabel: String {
    switch autoStopDelay {
    case .off: "Off"
    case .twoSeconds: "2 seconds"
    case .threeSeconds: "3 seconds"
    case .fiveSeconds: "5 seconds"
    }
  }

  /// Plain-text, non-PII diagnostic block ready to copy or include in a support email.
  public var formattedSummary: String {
    var lines = [
      "App: EnviousWispr \(versionDisplay)",
      "iOS: \(iosVersion)",
      "Device: \(deviceModel)",
      "Microphone: \(microphonePermission.label)",
      "Keyboard used: \(keyboardUsedBefore ? "Yes" : "No")",
      "Speech language: \(speechLanguageCode)",
      "AI polish: \(polishRoute.label)",
      "Auto-stop on silence: \(autoStopLabel)",
    ]
    if eg1KeyboardCrashCount > 0 {
      lines.append("EG-1 keyboard resets: \(eg1KeyboardCrashCount)")
    }
    return lines.joined(separator: "\n")
  }

  public var mailSubject: String {
    "EnviousWispr iPhone \(versionDisplay)"
  }

  public var mailBody: String {
    "\n\n---\n\(formattedSummary)"
  }

  public func mailtoURL(to address: String) -> URL? {
    let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedAddress.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = "mailto"
    components.path = trimmedAddress
    components.queryItems = [
      URLQueryItem(name: "subject", value: mailSubject),
      URLQueryItem(name: "body", value: mailBody),
    ]
    return components.url
  }

  private static func sanitizeToken(_ raw: String, fallback: String = "") -> String {
    let cleaned =
      raw
      .components(separatedBy: .newlines)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? fallback : cleaned
  }

  private static func sanitizeLanguageCode(_ raw: String) -> String {
    let trimmed = sanitizeToken(raw)
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
    guard !trimmed.isEmpty,
      trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) })
    else { return "Unknown" }
    return trimmed
  }
}

extension CloudPolishProvider {
  fileprivate var supportDisplayName: String {
    switch self {
    case .openAI: "OpenAI"
    case .gemini: "Gemini"
    case .claude: "Claude"
    case .selfHosted: "Self-hosted"
    }
  }
}
