import Foundation
import os

/// How much memory our keyboard has in use and left, so that a tester's iPhone can tell us the limit
/// iOS holds a keyboard to, which Apple does not publish. The keyboard writes numbers, and nothing
/// else, into the settings the two share, and the app shows them in a build for testing. Nothing is
/// sent. Every reading is off the main thread, so no key waits for one.
struct KeyboardMemory: Equatable {
  /// In bytes, at the last time the keyboard opened.
  var inUse: Int
  /// The most in use at any reading.
  var mostInUse: Int
  /// In use plus left, taken from one reading and never from two: iOS can change the limit while the
  /// keyboard lives. The smallest that any reading gave. 0 when iOS has never said what is left.
  var limit: Int

  /// What `earlier` readings say once this one is added. A keyboard that has not said it opened
  /// shows what it has in use now.
  static func adding(inUse: Int, left: Int, isOpening: Bool, to earlier: Self?) -> Self {
    let limit = [earlier?.limit ?? 0, left > 0 ? inUse + left : 0].filter { $0 > 0 }.min() ?? 0
    return Self(
      inUse: isOpening ? inUse : earlier?.inUse ?? inUse,
      mostInUse: max(earlier?.mostInUse ?? 0, inUse), limit: limit)
  }

  private static let key = "keyboard.memory"
  private static let queue = DispatchQueue(label: "keyboard-memory", qos: .utility)
  private static var settings: UserDefaults? { UserDefaults(suiteName: appGroup) }
  /// A newer build starts afresh: what an older one used says nothing about it.
  private static var build: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
  }

  static var recorded: Self? {
    guard let saved = settings?.dictionary(forKey: key), saved["build"] as? String == build,
      let inUse = saved["inUse"] as? Int, let mostInUse = saved["mostInUse"] as? Int,
      let limit = saved["limit"] as? Int
    else { return nil }
    return Self(inUse: inUse, mostInUse: mostInUse, limit: limit)
  }

  /// A moment after the keyboard has opened, once what opening it takes has been taken.
  static func noteOpening() {
    queue.asyncAfter(deadline: .now() + 1) { read(isOpening: true) }
  }

  /// Reads twice a second for as long as it is kept, which is while a dictation runs.
  final class Watch {
    private let timer: DispatchSourceTimer

    init() {
      timer = DispatchSource.makeTimerSource(queue: KeyboardMemory.queue)
      timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
      timer.setEventHandler { KeyboardMemory.read(isOpening: false) }
      timer.resume()
    }

    deinit { timer.cancel() }
  }

  /// One reading now, for a top that twice a second could miss, as while a model is loaded.
  static func readNow() {
    queue.sync { read(isOpening: false) }
  }

  private static func read(isOpening: Bool) {
    guard let inUse = footprint else { return }
    let earlier = recorded
    let now = adding(
      inUse: inUse, left: os_proc_available_memory(), isOpening: isOpening, to: earlier)
    guard now != earlier else { return }
    settings?.set(
      ["build": build, "inUse": now.inUse, "mostInUse": now.mostInUse, "limit": now.limit],
      forKey: key)
  }

  /// What iOS counts against this process's limit.
  static var footprint: Int? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? Int(info.phys_footprint) : nil
  }
}
