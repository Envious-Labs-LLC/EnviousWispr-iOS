import EnviousWisprModels
import SwiftUI

/// EG-1 is offered to everyone. To take it away, as if a real iPhone showed that it must not run
/// there, make this false: it leaves every screen, and an iPhone that chose it removes it.
enum ModelOffer {
  static var isOn: Bool { true }
}

extension UIDevice {
  /// The Action button came with the iPhone 15 Pro, which calls itself "iPhone16,1", and every
  /// iPhone since has it but the iPhone Duo, "iPhone19,4". Words that name the button are for
  /// those only.
  static let hasActionButton: Bool = {
    var name = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
    if name.isEmpty {
      var system = utsname()
      uname(&system)
      name = withUnsafeBytes(of: &system.machine) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
      }
    }
    guard name.hasPrefix("iPhone"),
      let generation = Int(name.dropFirst("iPhone".count).prefix { $0 != "," })
    else { return false }
    return generation >= 16 && name != "iPhone19,4"
  }()
}

extension ModelDownload {
  /// EG-1 on this iPhone. One for the whole app: iOS allows one session of a name.
  static let eg1: ModelDownload = {
    #if targetEnvironment(simulator)
      SimulatorModel.download()
    #else
      ModelDownload(model: .eg1Micro)
    #endif
  }()

  /// "607 MB" and "1.3 GB".
  static func size(_ bytes: Int64) -> String {
    let megabytes = Int((Double(bytes) / 1_000_000).rounded())
    guard megabytes >= 1000 else { return String(localized: "\(megabytes) MB") }
    let gigabytes = (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(1)))
    return String(localized: "\(gigabytes) GB")
  }
}

/// The EG-1 download while it is on its way, or stopped, the same on the AI polish page and on the
/// first page. Nothing before it starts and once it is done.
struct ModelRows: View {
  /// Under the bar: what happens to the words until EG-1 is ready.
  let whileComing: Text
  /// Under what stopped it.
  var whileStopped: Text?
  private let download = ModelDownload.eg1

  var body: some View {
    VStack(alignment: .leading, spacing: 10) { rows }
  }

  @ViewBuilder private var rows: some View {
    switch download.state {
    case .notDownloaded, .ready:
      EmptyView()
    case .notEnoughSpace(let needed, let free):
      ModelProblem(words: Self.shortage(needed: needed, free: free))
      note(whileStopped)
      action("Try again") { await download.start() }
      if download.hasFiles { ModelRemoveButton(title: "Remove") }
    case .downloading(let received):
      progress(Text("Downloading, \(of(received))"), received)
      note(whileComing)
      action("Pause") { await download.pause() }
    case .waiting(let wait, let received):
      waiting(for: wait, received)
    case .paused(let received):
      progress(Text("Paused at \(of(received))"), received)
      note(whileStopped)
      action("Resume") { await download.resume() }
      ModelRemoveButton(title: "Remove")
    case .checking:
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking the download")
      }
      .accessibilityElement(children: .combine)
      note(whileComing)
    case .damaged:
      ModelProblem(words: Self.damaged)
      note(whileStopped)
      action("Download again") { await download.start() }
    case .failed:
      ModelProblem(words: Self.failed)
      note(whileStopped)
      action("Try again") { await download.start() }
      ModelRemoveButton(title: "Remove")
    }
  }

  @ViewBuilder private func waiting(for wait: ModelDownload.Wait, _ received: Int64) -> some View {
    switch wait {
    case .wifi:
      if received == 0 {
        Text("Waiting for Wi-Fi to download \(ModelDownload.size(download.model.downloadBytes)).")
      } else {
        progress(Text("Waiting for Wi-Fi, \(of(received))"), received)
      }
      note(whileComing)
      action("Use cellular data") { await download.useCellularData() }
      note(Text("For this download only"))
    case .lowData, .hotspot:
      (wait == .lowData
        ? Text("This Wi-Fi is set to save data.") : Text("This Wi-Fi is a phone hotspot."))
      if received > 0 { progress(Text(of(received)), received) }
      note(whileComing)
      action("Download \(ModelDownload.size(download.model.downloadBytes)) anyway") {
        await download.useCellularData()
      }
    case .internet:
      Text("No internet. It goes on when you are back online.")
      if received > 0 { progress(Text(of(received)), received) }
      note(whileComing)
    }
    if received == 0 {
      action("Cancel") { await OnDevicePolish.choice.remove() }
    } else {
      action("Pause") { await download.pause() }
    }
  }

  @ViewBuilder private func note(_ words: Text?) -> some View {
    words?.font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
  }

  private func action(_ title: LocalizedStringKey, _ act: @escaping () async -> Void) -> some View {
    Button(title) { Task { await act() } }.buttonStyle(.second)
  }

  private func progress(_ words: Text, _ received: Int64) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      words
      // The words say how far it is.
      ProgressView(value: Double(received), total: Double(download.model.downloadBytes))
        .accessibilityHidden(true)
    }
  }

  /// "212 of 607 MB"
  private func of(_ received: Int64) -> String {
    String(
      localized:
        "\(Int(received / 1_000_000)) of \(ModelDownload.size(download.model.downloadBytes))")
  }

  private static var damaged: String {
    String(localized: "The download was damaged, so it was thrown away.")
  }

  private static var failed: String {
    String(localized: "The download did not finish. Try again later.")
  }

  private static func shortage(needed: Int64, free: Int64) -> String {
    String(
      localized:
        "Not enough space. EG-1 needs \(ModelDownload.size(needed)) free and this iPhone has \(ModelDownload.size(free))."
    )
  }

  /// What VoiceOver says when the download comes to rest.
  static var announcement: String? {
    switch ModelDownload.eg1.state {
    case .notEnoughSpace(let needed, let free): shortage(needed: needed, free: free)
    case .waiting: String(localized: "The EG-1 download is waiting.")
    case .ready: String(localized: "EG-1 is downloaded.")
    case .damaged: damaged
    case .failed: failed
    default: nil
    }
  }
}

/// What went wrong with EG-1, in red.
struct ModelProblem: View {
  let words: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
      Text(words)
    }
    .foregroundStyle(Color(Palette.problem))
  }
}

/// Removes EG-1, after asking.
struct ModelRemoveButton: View {
  let title: LocalizedStringKey
  @State private var isAsking = false

  var body: some View {
    Button(role: .destructive) {
      isAsking = true
    } label: {
      Text(title).frame(minHeight: 44).contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .font(.subheadline.weight(.semibold))
    .foregroundStyle(Color(Palette.problem))
    .closesForDictation($isAsking)
    .confirmationDialog(
      "Remove EG-1 from this iPhone?", isPresented: $isAsking, titleVisibility: .visible
    ) {
      Button("Remove EG-1", role: .destructive) {
        Task { await OnDevicePolish.choice.remove() }
      }
    } message: {
      Text("Dictation keeps working. You can download it again.")
    }
    .disabled(ModelDownload.eg1.isRemoving)
  }
}
