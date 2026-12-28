import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprModels
import Foundation
import Network
import UIKit
import os

/// One thing a report says beside the words. The names are those of the server's `row.js`.
enum Fact: Codable, Equatable, Sendable {
  case flag(Bool)
  case number(Double)
  case text(String)

  init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer()
    if let flag = try? value.decode(Bool.self) {
      self = .flag(flag)
    } else if let number = try? value.decode(Double.self) {
      self = .number(number)
    } else {
      self = .text(try value.decode(String.self))
    }
  }

  func encode(to encoder: any Encoder) throws {
    var value = encoder.singleValueContainer()
    switch self {
    case .flag(let flag): try value.encode(flag)
    case .number(let number): try value.encode(number)
    case .text(let text): try value.encode(text)
    }
  }
}

typealias Facts = [String: Fact]

extension Facts {
  /// What could not be read is left out, never sent as 0.
  mutating func add(_ name: String, _ value: String?) { self[name] = value.map(Fact.text) }
  mutating func add(_ name: String, _ value: Bool?) { self[name] = value.map(Fact.flag) }
  mutating func add(_ name: String, _ value: Double?) { self[name] = value.map(Fact.number) }
  mutating func add(_ name: String, _ value: Int?) { add(name, value.map(Double.init)) }
  mutating func add(megabytes name: String, _ bytes: Int?) {
    add(name, bytes.flatMap { $0 > 0 ? ($0 + (1 << 19)) >> 20 : nil })
  }
}

/// What a tester's iPhone is, and the state it is in.
enum PhoneFacts {
  private static let started = ContinuousClock.now
  private static let warnings = OSAllocatedUnfairLock(initialState: 0)

  /// Once, as the app or the keyboard starts.
  @MainActor static func startCounting() {
    _ = started
    UIDevice.current.isBatteryMonitoringEnabled = true
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
    ) { _ in warnings.withLock { $0 += 1 } }
  }

  /// Reads files, so never on the main thread.
  @concurrent static func read(inKeyboard: Bool) async -> Facts {
    var facts = await battery()
    facts.add("device_model", model)
    let os = ProcessInfo.processInfo.operatingSystemVersion
    facts.add("os_version", "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
    let gigabyte = Double(1 << 30)
    facts.add(
      "memory_gb", (Double(ProcessInfo.processInfo.physicalMemory) / gigabyte).rounded(.up))
    let info = Bundle.main.infoDictionary
    facts.add("app_version", info?["CFBundleShortVersionString"] as? String)
    facts.add("app_build", info?["CFBundleVersion"] as? String)
    facts.add("app_language", Bundle.main.preferredLocalizations.first)

    // The keyboard dictates only with Full Access, and the app cannot ask.
    if inKeyboard { facts.add("full_access", true) }
    facts.add("microphone_allowed", MicrophonePermission.isAllowed)
    facts.add("keyboard_on", KeyboardSetup.isDone)
    settings(into: &facts)

    facts.add(megabytes: "free_mb", os_proc_available_memory())
    if inKeyboard { facts.add(megabytes: "keyboard_in_use_mb", KeyboardMemory.footprint) }
    let memory = KeyboardMemory.recorded
    facts.add(megabytes: "keyboard_most_mb_since_install", memory?.mostInUse)
    facts.add(megabytes: "keyboard_limit_mb_since_install", memory?.limit)
    facts.add("memory_warnings", warnings.withLock { $0 })
    facts.add("heat", heat)
    facts.add("low_power", ProcessInfo.processInfo.isLowPowerModeEnabled)
    facts.add("seconds_since_start", (started.duration(to: .now) / .seconds(1)).rounded())
    return facts
  }

  private static func settings(into facts: inout Facts) {
    if let polish = PolishSettings(appGroup: appGroup) {
      facts.add("eg1_choice", polish.onDevice?.rawValue ?? "off")
      facts.add("polish_provider", polish.provider?.rawValue ?? "off")
    }
    let shared = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup)
    if let shared {
      let eg1 = Model.eg1Micro
      let folder = eg1.root(in: shared).appending(path: eg1.revision)
      facts.add("eg1_downloaded", FileManager.default.fileExists(atPath: folder.path))
    }
    facts.add("cleanup_on", CleanupSettingsStore(appGroup: appGroup)?.read().isOn)
    facts.add("own_words", CustomDictionaryStore.words(in: appGroup).count)
    facts.add("snippets", SnippetStore.vocabulary(in: appGroup).snippets.count)
  }

  static func network() async -> String? {
    for await path in NWPathMonitor() {
      guard path.status == .satisfied else { return "offline" }
      if path.usesInterfaceType(.wifi) { return "wifi" }
      return path.usesInterfaceType(.cellular) ? "cellular" : "other"
    }
    return nil
  }

  @MainActor private static func battery() -> Facts {
    var facts = Facts()
    let device = UIDevice.current
    if device.batteryLevel >= 0 {
      // In tens: closer than that helps nobody.
      facts.add("battery_percent", Int((device.batteryLevel * 10).rounded()) * 10)
    }
    switch device.batteryState {
    case .charging, .full: facts.add("charging", true)
    case .unplugged: facts.add("charging", false)
    default: break
    }
    return facts
  }

  private static var heat: String? {
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: "nominal"
    case .fair: "fair"
    case .serious: "serious"
    case .critical: "critical"
    @unknown default: nil
    }
  }

  private static var model: String? {
    #if targetEnvironment(simulator)
      return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
    #else
      var system = utsname()
      uname(&system)
      return withUnsafeBytes(of: &system.machine) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
      }
    #endif
  }
}
