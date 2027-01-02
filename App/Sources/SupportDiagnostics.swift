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

  static func collect() async -> SupportDiagnostics {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    let iosVersion = UIDevice.current.systemVersion
    let deviceModel = UIDevice.modelIdentifier
    let microphone = mapMicrophone(AVAudioApplication.shared.recordPermission)
    let keyboardUsed = KeyboardSetup.isDone
    let languageCode = LanguageList.app.current.bcp47
    let defaults = UserDefaults(suiteName: appGroup)
    let settings = PolishSettings(appGroup: appGroup)
    let onDevice = ModelOffer.isOn ? OnDevicePolish.choice.choice : nil
    let onDeviceReady = OnDevicePolish.choice.isReady

    let polishRoute: SupportDiagnostics.PolishRoute
    if onDevice == .on {
      polishRoute = .onDeviceEG1(isReady: onDeviceReady)
    } else {
      let eg1Waiting = (onDevice == .waiting)
      let provider = settings?.provider ?? PolishSetup.lastEditedProvider(in: defaults)
      if let provider {
        let isComplete = settings?.provider == provider && settings?.chosenModel != nil
        let keyPresence = await PolishKeys(appGroup: appGroup).presence(for: provider)
        polishRoute = .cloud(
          provider: provider,
          keyPresence: keyPresence,
          isSetupComplete: isComplete,
          eg1Waiting: eg1Waiting
        )
      } else {
        let keyAbsence = await PolishSetup.cloudKeyAbsence(keys: PolishKeys(appGroup: appGroup))
        switch keyAbsence {
        case nil:
          polishRoute = .offKeychainUnavailable(eg1Waiting: eg1Waiting)
        case false:
          polishRoute = .offSavedKey(eg1Waiting: eg1Waiting)
        case true:
          polishRoute = .off(eg1Waiting: eg1Waiting)
        }
      }
    }

    let (autoStopDelay, crashCount) = await Task.detached(priority: .utility) {
      let delay = SilenceStopSettingsStore(appGroup: appGroup)?.read().delay ?? .off
      let crashes = Self.readEG1KeyboardCrashCount(appGroup: appGroup, build: build)
      return (delay, crashes)
    }.value

    return SupportDiagnostics(
      appVersion: version,
      appBuild: build,
      iosVersion: iosVersion,
      deviceModel: deviceModel,
      microphonePermission: microphone,
      keyboardUsedBefore: keyboardUsed,
      speechLanguageCode: languageCode,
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
