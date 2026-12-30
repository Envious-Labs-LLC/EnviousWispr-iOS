import EnviousWisprModels
import SwiftUI

/// EG-1 is offered to everyone. To take it away, as if a real iPhone showed that it must not run
/// there, make this false: it leaves every screen, and an iPhone that chose it removes it.
enum ModelOffer {
  static var isOn: Bool { true }
}

extension ModelDownload {
  /// EG-1 on this iPhone. One for the whole app: iOS allows one session of a name.
  static let eg1: ModelDownload = {
    #if targetEnvironment(simulator)
      SimulatorModel.download()
    #else
      ModelDownload(model: .eg1Micro, root: Model.eg1Micro.home(sharedIn: appGroup))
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
      if download.hasFiles { remove }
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
      remove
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
      remove
    }
  }

  /// Not under an update: it would take the model that polishes too.
  @ViewBuilder private var remove: some View {
    if !download.isUpdate { ModelRemoveButton(title: "Remove") }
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
    if received == 0, !download.isUpdate {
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

/// A new version of EG-1 on its way, or stopped, under what EG-1 is doing meanwhile.
struct ModelUpdateRows: View {
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    if download.isUpdate {
      title
      if choice.trouble == nil {
        ModelRows(
          whileComing: Text("EG-1 keeps polishing meanwhile."),
          whileStopped: Text("EG-1 keeps polishing with the version you have."))
      } else {
        ModelRows(whileComing: Text(EG1Words.untilReady))
      }
    } else if choice.updateCouldNotStart {
      title
      ModelProblem(words: String(localized: "It could not start on this iPhone."))
      Text("EG-1 keeps polishing with the version you have.")
        .font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
      Button("Try again") { Task { await choice.tryAgain() } }.buttonStyle(.second)
    }
  }

  private var title: some View { Text("New version of EG-1").fontWeight(.semibold) }
}

/// The setting for every model download.
struct CellularDataSection: View {
  private let download = ModelDownload.eg1

  var body: some View {
    Section {
      Toggle(
        "Download models on cellular data",
        isOn: Binding(
          get: { download.allowsCellularData },
          set: { allowed in Task { await download.allowCellularData(allowed) } })
      )
      .tint(Color(Palette.on))
      .listRowSeparator(.hidden)
      Text(
        download.allowsCellularData
          ? "Models download on Wi-Fi or cellular data." : "Models download on Wi-Fi only."
      )
      .font(.footnote)
      .foregroundStyle(Color(Palette.secondaryText))
    }
    .listRowBackground(Color(Palette.surface))
  }
}

extension View {
  /// Asks once for each new model that waits for Wi-Fi while the iPhone is on cellular data.
  func asksAboutCellularData() -> some View { modifier(CellularDataQuestion()) }
}

private struct CellularDataQuestion: ViewModifier {
  @Environment(\.scenePhase) private var scenePhase
  @State private var isAsking = false
  private let download = ModelDownload.eg1

  func body(content: Content) -> some View {
    content
      .onChange(of: download.asksAboutCellularData, initial: true) { ask() }
      .onChange(of: scenePhase) { if scenePhase == .active { ask() } }
      .alert("New polish model available", isPresented: $isAsking) {
        Button("Download now") { answer(downloadNow: true) }
        Button("Wait for Wi-Fi", role: .cancel) { answer(downloadNow: false) }
      } message: {
        Text(words)
      }
      // Not answered then, so it comes back when the app is next opened.
      .closesForDictation($isAsking)
  }

  private func ask() {
    isAsking = download.asksAboutCellularData && AppDictation.shared.page == .closed
  }

  private var words: String {
    let size = ModelDownload.size(download.model.downloadBytes)
    return download.isUpdate && OnDevicePolish.choice.trouble == nil
      ? String(
        localized:
          "The update is \(size). Download it now on cellular data, or wait for Wi-Fi. AI polish keeps working with your current model until it finishes."
      )
      : String(
        localized: "The update is \(size). Download it now on cellular data, or wait for Wi-Fi.")
  }

  private func answer(downloadNow: Bool) {
    Task { await download.answerAboutCellularData(downloadNow: downloadNow) }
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
