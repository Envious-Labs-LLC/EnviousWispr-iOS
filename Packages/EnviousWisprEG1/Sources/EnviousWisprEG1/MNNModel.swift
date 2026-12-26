import CEG1
import CryptoKit
import Foundation

/// EG-1 Micro, loaded in MNN.
final class MNNModel: EG1Model {
  /// Always the same: the copy MNN makes of the model depends on it.
  private static let threads = 4
  /// Prompt and answer together. It bounds the model's memory, near 250 MB at the most, and speech
  /// in parts of at most 700 characters stays well under it.
  private static let tokenLimit: Int32 = 1_200

  private let model: OpaquePointer

  init?(config: URL, prepared: URL) {
    var path = prepared.path(percentEncoded: false)
    while path.hasSuffix("/") { path.removeLast() }
    guard
      let model = ceg1_load(config.path(percentEncoded: false), Self.settings(preparedIn: path))
    else { return nil }
    self.model = model
  }

  deinit { ceg1_free(model) }

  func start(system: String, user: String, maxTokens: Int) -> Bool {
    ceg1_start(model, system, user, Int32(maxTokens), Self.tokenLimit)
  }

  func step() -> EG1Step {
    switch ceg1_step(model) {
    case CEG1_MORE: .more
    case CEG1_STOPPED: .stopped
    case CEG1_CAPPED: .capped
    default: .failed
    }
  }

  var answer: String { String(cString: ceg1_answer(model)) }

  /// Names a copy made by this engine, with these settings, for this chip.
  static var key: String {
    let settings = SHA256.hash(data: Data(settings(preparedIn: "").utf8))
    let digest = settings.prefix(4).map { String(format: "%02x", $0) }.joined()
    return "\(String(cString: ceg1_build()))-\(digest)-\(machine)"
  }

  private static func settings(preparedIn folder: String) -> String {
    let settings: [String: Any] = [
      "backend_type": "cpu", "thread_num": threads, "precision": "low", "memory": "low",
      "sampler_type": "greedy", "reuse_kv": false, "use_mmap": true, "tmp_path": folder,
      "jinja": ["context": ["enable_thinking": false]],
    ]
    let data = try? JSONSerialization.data(withJSONObject: settings, options: .sortedKeys)
    return String(decoding: data ?? Data(), as: UTF8.self)
  }

  private static var machine: String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}
