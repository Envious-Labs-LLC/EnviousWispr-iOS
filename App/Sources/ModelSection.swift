import EnviousWisprModels
import SwiftUI

/// Whether the app offers EG-1 yet. No public build does until a real iPhone has shown that the
/// download finishes in the background and that EG-1 runs well. A build made with the flag
/// `EG1_OFFER` offers it, for that check.
enum ModelOffer {
  static var isOn: Bool {
    #if EG1_OFFER
      true
    #elseif targetEnvironment(simulator)
      UserDefaults.standard.bool(forKey: "offerEG1")
    #else
      false
    #endif
  }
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
}

/// EG-1 on this iPhone: its size, its download and its removal.
struct ModelSection: View {
  private let download = ModelDownload.eg1
  @State private var isAskingToRemove = false

  var body: some View {
    Section {
      rows
    } header: {
      Text("EG-1, on this iPhone").quiet()
        .task { await download.open() }
        .announcing(announcement)
    } footer: {
      NavigationLink("EG-1 license") { AcknowledgementsView() }
    }
    .listRowBackground(Color(Palette.surface))
  }

  @ViewBuilder private var rows: some View {
    switch download.state {
    case .notDownloaded:
      introduction
      Text(
        "\(size(download.model.downloadBytes)) download. About \(size(download.model.installedBytes)) on your iPhone once it runs. Downloads on Wi-Fi."
      )
      .foregroundStyle(Color(Palette.secondaryText))
      Button("Download") { Task { await download.start() } }
    case .notEnoughSpace(let needed, let free):
      introduction
      problem(shortage(needed: needed, free: free))
      Button("Try again") { Task { await download.start() } }
      if download.hasFiles { removeButton("Remove") }
    case .downloading(let received):
      progress(Text("Downloading, \(of(received))"), received)
      Text("You can use other apps while it downloads.")
        .foregroundStyle(Color(Palette.secondaryText))
      Button("Pause") { Task { await download.pause() } }
    case .waiting(let wait, let received):
      waiting(for: wait, received)
    case .paused(let received):
      progress(Text("Paused at \(of(received))"), received)
      Button("Resume") { Task { await download.resume() } }
      removeButton("Remove")
    case .checking:
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking the download")
      }
      .accessibilityElement(children: .combine)
    case .ready(let bytes):
      Text("Downloaded. Uses \(size(bytes)) on this iPhone.")
      removeButton("Remove EG-1")
    case .damaged:
      problem(String(localized: "The download was damaged, so it was thrown away."))
      Button("Download again") { Task { await download.start() } }
    case .failed:
      problem(String(localized: "The download did not finish. Try again later."))
      Button("Try again") { Task { await download.start() } }
      removeButton("Remove")
    }
  }

  @ViewBuilder private func waiting(for wait: ModelDownload.Wait, _ received: Int64) -> some View {
    switch wait {
    case .wifi:
      if received == 0 {
        Text("Waiting for Wi-Fi to download \(size(download.model.downloadBytes)).")
      } else {
        progress(Text("Waiting for Wi-Fi, \(of(received))"), received)
      }
      Button {
        Task { await download.useCellularData() }
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text("Use cellular data")
          Text("For this download only")
            .font(.footnote)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }
    case .lowData, .hotspot:
      (wait == .lowData
        ? Text("This Wi-Fi is set to save data.") : Text("This Wi-Fi is a phone hotspot."))
      if received > 0 { progress(Text(of(received)), received) }
      Button("Download \(size(download.model.downloadBytes)) anyway") {
        Task { await download.useCellularData() }
      }
    case .internet:
      Text("No internet. It goes on when you are back online.")
      if received > 0 { progress(Text(of(received)), received) }
    }
    if received == 0 {
      Button("Cancel") { Task { await OnDevicePolish.choice.remove() } }
    } else {
      Button("Pause") { Task { await download.pause() } }
    }
  }

  private var introduction: some View {
    Text("Our own AI polish. It runs on your iPhone, with no key and no account.")
  }

  private func problem(_ words: String) -> some View {
    Text(words).foregroundStyle(Color(Palette.problem))
  }

  private func progress(_ words: Text, _ received: Int64) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      words
      // The words say how far it is.
      ProgressView(value: Double(received), total: Double(download.model.downloadBytes))
        .accessibilityHidden(true)
    }
  }

  private func removeButton(_ title: LocalizedStringKey) -> some View {
    Button(title, role: .destructive) { isAskingToRemove = true }
      .foregroundStyle(Color(Palette.problem))
      .closesForDictation($isAskingToRemove)
      .confirmationDialog(
        "Remove EG-1 from this iPhone?", isPresented: $isAskingToRemove, titleVisibility: .visible
      ) {
        Button("Remove EG-1", role: .destructive) {
          Task { await OnDevicePolish.choice.remove() }
        }
      } message: {
        Text("Dictation keeps working. You can download it again.")
      }
      .disabled(download.isRemoving)
  }

  private func shortage(needed: Int64, free: Int64) -> String {
    String(
      localized:
        "Not enough space. EG-1 needs \(size(needed)) free and this iPhone has \(size(free)).")
  }

  /// What VoiceOver says when the download comes to rest.
  private var announcement: String? {
    switch download.state {
    case .notEnoughSpace(let needed, let free): shortage(needed: needed, free: free)
    case .waiting: String(localized: "The EG-1 download is waiting.")
    case .ready: String(localized: "EG-1 is downloaded.")
    case .damaged: String(localized: "The download was damaged, so it was thrown away.")
    case .failed: String(localized: "The download did not finish. Try again later.")
    default: nil
    }
  }

  /// "212 of 607 MB"
  private func of(_ received: Int64) -> String {
    String(localized: "\(Int(received / 1_000_000)) of \(size(download.model.downloadBytes))")
  }

  /// "607 MB" and "1.3 GB".
  private func size(_ bytes: Int64) -> String {
    let megabytes = Int((Double(bytes) / 1_000_000).rounded())
    guard megabytes >= 1000 else { return String(localized: "\(megabytes) MB") }
    let gigabytes = (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(1)))
    return String(localized: "\(gigabytes) GB")
  }
}
