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

/// The EG-1 download while it is on its way, or stopped: one line, a bar while there is something to
/// show, and at most one thing to do. Nothing before it starts and once it is done.
struct ModelRows: View {
  private let download = ModelDownload.eg1

  var body: some View {
    VStack(alignment: .leading, spacing: 10) { rows }
  }

  @ViewBuilder private var rows: some View {
    switch download.state {
    case .notDownloaded, .ready:
      EmptyView()
    case .notEnoughSpace(let needed, let free):
      if download.isUpdate {
        // It goes on by itself when the app is opened with room, and the earlier one works.
        Text(Self.shortage(needed: needed, free: free))
      } else {
        ModelProblem(words: Self.shortage(needed: needed, free: free))
        action("Try again") { await download.start() }
        if download.hasFiles { remove }
      }
    case .downloading(let received):
      progress(
        download.isUpdate
          ? Text("Updating, \(of(received))") : Text("Downloading, \(of(received))"),
        received, "Pause", symbol: "pause.fill"
      ) { await download.pause() }
    case .waiting(let wait, let received):
      waiting(for: wait, received)
    case .paused(let received):
      progress(
        download.isUpdate
          ? Text("Update paused, \(of(received))") : Text("Paused, \(of(received))"),
        received, "Resume", symbol: "play.fill"
      ) { await download.resume() }
      remove
    case .checking:
      EG1Preparing(isUpdate: download.isUpdate)
    case .damaged, .failed:
      ModelProblem(words: Self.stopped)
      action("Try again") { await download.start() }
      if download.hasFiles { remove }
    }
  }

  /// Not under an update: it would take the model that polishes too.
  @ViewBuilder private var remove: some View {
    if !download.isUpdate { ModelRemoveButton(title: "Remove") }
  }

  @ViewBuilder private func waiting(for wait: ModelDownload.Wait, _ received: Int64) -> some View {
    if received > 0 || download.isUpdate {
      progress(words(for: wait), received, saysHowFar: false, "Pause", symbol: "pause.fill") {
        await download.pause()
      }
    } else {
      words(for: wait)
    }
    switch wait {
    case .wifi: action("Use cellular data") { await download.useCellularData() }
    case .lowData, .hotspot:
      action(download.isUpdate ? "Update anyway" : "Download anyway") {
        await download.useCellularData()
      }
    case .internet: EmptyView()
    }
    // Nothing has come yet, so nothing is lost.
    if received == 0, !download.isUpdate {
      action("Cancel") { await OnDevicePolish.choice.remove() }
    }
  }

  private func words(for wait: ModelDownload.Wait) -> Text {
    switch wait {
    case .wifi:
      download.isUpdate ? Text("Update waiting for Wi-Fi") : Text("Waiting for Wi-Fi")
    case .internet:
      download.isUpdate ? Text("Update waiting for internet") : Text("Waiting for internet")
    case .lowData: Text("This Wi-Fi is set to save data")
    case .hotspot: Text("This Wi-Fi is a phone hotspot")
    }
  }

  private func action(_ title: LocalizedStringKey, _ act: @escaping () async -> Void) -> some View {
    Button(title) { Task { await act() } }.buttonStyle(.second)
  }

  /// The bar with its one button beside it, as in a music app.
  private func progress(
    _ words: Text, _ received: Int64, saysHowFar: Bool = true, _ title: LocalizedStringKey,
    symbol: String, _ act: @escaping () async -> Void
  ) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 8) {
        words
        ProgressView(value: Double(received), total: Double(download.model.downloadBytes))
          .accessibilityLabel(Text(of(received)))
          .accessibilityHidden(saysHowFar)
      }
      Button {
        Task { await act() }
      } label: {
        Label(title, systemImage: symbol)
          .labelStyle(.iconOnly)
          // The sign stays inside its circle.
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .frame(width: 44, height: 44)
          .background(Color(Palette.tint), in: .circle)
          .contentShape(.circle)
      }
      .buttonStyle(.borderless)
      .foregroundStyle(Color(Palette.accent))
    }
  }

  /// "212 of 607 MB"
  private func of(_ received: Int64) -> String {
    String(
      localized:
        "\(Int(received / 1_000_000)) of \(ModelDownload.size(download.model.downloadBytes))")
  }

  private static var stopped: String {
    ModelDownload.eg1.isUpdate
      ? String(localized: "The update stopped.") : String(localized: "The download stopped.")
  }

  /// What to make free, rounded up, so that it is enough.
  private static func shortage(needed: Int64, free: Int64) -> String {
    let step: Int64 = needed - free > 900_000_000 ? 100_000_000 : 10_000_000
    let missing = ModelDownload.size((needed - free + step - 1) / step * step)
    return ModelDownload.eg1.isUpdate
      ? String(localized: "Free up \(missing) to update EG-1.")
      : String(localized: "Free up \(missing) to download EG-1.")
  }

  /// What VoiceOver says when the download comes to rest.
  static var announcement: String? {
    switch ModelDownload.eg1.state {
    case .notEnoughSpace(let needed, let free): shortage(needed: needed, free: free)
    case .waiting: String(localized: "The EG-1 download is waiting.")
    case .ready: String(localized: "EG-1 is downloaded.")
    case .damaged, .failed: stopped
    default: nil
    }
  }
}

/// A new version of EG-1 on its way, or stopped.
struct ModelUpdateRows: View {
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    if download.isUpdate {
      ModelRows()
    } else if choice.updateCouldNotStart {
      ModelProblem(words: String(localized: "The update did not work."))
      Button("Try again") { Task { await choice.tryAgain() } }.buttonStyle(.second)
    }
  }
}

/// The setting for every model download.
struct CellularDataSection: View {
  private let download = ModelDownload.eg1

  var body: some View {
    Section {
      Toggle(
        "Download on cellular",
        isOn: Binding(
          get: { download.allowsCellularData },
          set: { allowed in Task { await download.allowCellularData(allowed) } })
      )
      .tint(Color(Palette.on))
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
      .alert("Update EG-1?", isPresented: $isAsking) {
        Button("Update now") { answer(downloadNow: true) }
        Button("Wait for Wi-Fi", role: .cancel) { answer(downloadNow: false) }
      } message: {
        Text("Uses \(size) of cellular data.")
      }
      // Not answered then, so it comes back when the app is next opened.
      .closesForDictation($isAsking)
  }

  private func ask() {
    isAsking = download.asksAboutCellularData && AppDictation.shared.page == .closed
  }

  /// What is left of it.
  private var size: String {
    let received = if case .waiting(_, let received) = download.state { received } else { Int64(0) }
    return ModelDownload.size(download.model.downloadBytes - received)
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
