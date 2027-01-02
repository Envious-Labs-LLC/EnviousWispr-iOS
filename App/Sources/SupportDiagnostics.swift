import AVFAudio
import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import UIKit

/// Collects strictly non-PII setup metadata from the app for support emails and copied diagnostics.
@MainActor enum SupportDiagnosticsCollector {
  private struct EG1Deaths: Decodable {
    let build: String
    let count: Int
  }

  static func baseline() -> SupportDiagnostics {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    let iosVersion = UIDevice.current.systemVersion
    let deviceModel = UIDevice.modelIdentifier
    let microphone = mapMicrophone(AVAudioApplication.shared.recordPermission)
    let keyboardUsed = KeyboardSetup.isDone
    let languageCode = LanguageList.app.current.bcp47
    let settings = PolishSettings(appGroup: appGroup)
    let onDevice = ModelOffer.isOn ? OnDevicePolish.choice.choice : nil
    let onDeviceReady = OnDevicePolish.choice.isReady

    let polishRoute: SupportDiagnostics.PolishRoute
    if let onDevice {
      polishRoute = .onDeviceEG1(isReady: onDevice == .on && onDeviceReady)
    } else if let provider = settings?.provider {
      let isComplete =
        settings?.model(for: provider) != nil && settings?.isAllowed(provider) == true
      polishRoute = .cloud(provider: provider, keyPresence: nil, isSetupComplete: isComplete)
    } else {
      polishRoute = .off
    }

    return SupportDiagnostics(
      appVersion: version,
      appBuild: build,
      iosVersion: iosVersion,
      deviceModel: deviceModel,
      microphonePermission: microphone,
      keyboardUsedBefore: keyboardUsed,
      speechLanguageCode: languageCode,
      polishRoute: polishRoute,
      autoStopDelay: .off,
      eg1KeyboardCrashCount: 0
    )
  }

  static func collect() async -> SupportDiagnostics {
    let initial = baseline()
    let settings = PolishSettings(appGroup: appGroup)
    let onDevice = ModelOffer.isOn ? OnDevicePolish.choice.choice : nil
    let onDeviceReady = OnDevicePolish.choice.isReady
    let cloudProvider = onDevice == nil ? settings?.provider : nil
    let cloudComplete =
      cloudProvider.map {
        settings?.model(for: $0) != nil && settings?.isAllowed($0) == true
      } ?? false
    let build = initial.appBuild

    let keyPresence: KeyPresence? =
      if let cloudProvider {
        await PolishKeys(appGroup: appGroup).presence(for: cloudProvider)
      } else {
        nil
      }

    let (autoStopDelay, crashCount) = await Task.detached(priority: .utility) {
      let delay = SilenceStopSettingsStore(appGroup: appGroup)?.read().delay ?? .off
      let crashes = Self.readEG1KeyboardCrashCount(appGroup: appGroup, build: build)
      return (delay, crashes)
    }.value

    let polishRoute: SupportDiagnostics.PolishRoute
    if let onDevice {
      polishRoute = .onDeviceEG1(isReady: onDevice == .on && onDeviceReady)
    } else if let cloudProvider {
      polishRoute = .cloud(
        provider: cloudProvider,
        keyPresence: keyPresence,
        isSetupComplete: cloudComplete
      )
    } else {
      polishRoute = .off
    }

    return SupportDiagnostics(
      appVersion: initial.appVersion,
      appBuild: initial.appBuild,
      iosVersion: initial.iosVersion,
      deviceModel: initial.deviceModel,
      microphonePermission: initial.microphonePermission,
      keyboardUsedBefore: initial.keyboardUsedBefore,
      speechLanguageCode: initial.speechLanguageCode,
      polishRoute: polishRoute,
      autoStopDelay: autoStopDelay,
      eg1KeyboardCrashCount: crashCount
    )
  }

  private static func mapMicrophone(
    _ permission: AVAudioApplication.recordPermission
  ) -> SupportDiagnostics.MicrophoneStatus {
    switch permission {
    case .granted: .allowed
    case .undetermined: .notAsked
    case .denied: .denied
    @unknown default: .unknown
    }
  }

  private nonisolated static func readEG1KeyboardCrashCount(
    appGroup: String,
    build: String
  ) -> Int {
    guard !build.isEmpty,
      let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return 0 }
    let deathsURL = shared.appending(path: "KeyboardEG1/deaths.json")
    guard let data = try? Data(contentsOf: deathsURL),
      let decoded = try? JSONDecoder().decode(EG1Deaths.self, from: data),
      decoded.build == build
    else { return 0 }
    return max(0, decoded.count)
  }
}
