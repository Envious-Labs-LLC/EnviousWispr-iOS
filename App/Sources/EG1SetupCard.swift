import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprEG1
import EnviousWisprModels
import SwiftUI

/// EG-1 on the first page, in one row that leads to the AI polish page: until the person says no,
/// or takes it and dictates with it. That page comes only after the first setup, finished or put
/// off with "Not now".
struct EG1SetupCard: View {
  static let dismissedKey = "eg1.cardDismissed"

  /// Said no, chose something on the AI polish page, or dictated with EG-1: it does not come back.
  static func dismiss() {
    if ModelOffer.isOn { UserDefaults.standard.set(true, forKey: dismissedKey) }
  }

  let isDismissed: Bool
  /// Nil until the Keychain has answered.
  let hasNoKey: Bool?
  let openPolish: () -> Void
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if ModelOffer.isOn, !isDismissed,
      choice.choice != nil
        || (hasNoKey == true && PolishSettings(appGroup: appGroup)?.provider == nil)
    {
      HStack(spacing: 4) {
        Button(action: openPolish) {
          HStack(spacing: CardSymbol.gap) {
            if !textSize.isAccessibilitySize { EG1Mark() }
            VStack(alignment: .leading, spacing: 3) {
              Text(title).font(.headline)
              note.font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(Palette.text))
        .accessibilityIdentifier("EG-1 offer")
        if choice.choice == nil {
          Button {
            Self.dismiss()
          } label: {
            // Inside the label, or only the cross itself takes a tap.
            Label("Not now", systemImage: "xmark")
              .labelStyle(.iconOnly)
              .frame(width: 44, height: 44)
              .contentShape(.rect)
          }
          .buttonStyle(.borderless)
          .font(.footnote.weight(.bold))
          .foregroundStyle(Color(Palette.secondaryText))
          .padding(.trailing, -12)
        } else {
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityHidden(true)
        }
      }
      .cardListRow()
      .announcing(isUpToDate ? nil : ModelRows.announcement)
      .announcing(choice.choice == .on ? String(localized: "EG-1 is ready. Tap Dictate.") : nil)
    }
  }

  private var title: LocalizedStringResource {
    choice.choice == nil ? "Free AI polish with EG-1" : "AI polish with EG-1"
  }

  private var note: Text {
    guard choice.choice != nil else { return Text("Cleaner writing, made on your iPhone.") }
    if let trouble = choice.trouble { return Text(EG1Words.couldNotStart(trouble)) }
    if isUpToDate { return Text("EG-1 is ready. Tap Dictate.") }
    switch download.state {
    case .ready:
      return choice.choice == .on
        ? Text("EG-1 is ready. Tap Dictate.") : Text("Getting EG-1 ready. This takes a moment.")
    case .notDownloaded: return Text(EG1Words.notHere)
    case .downloading: return Text("Downloading. Tap to see how far.")
    case .paused: return Text("Download paused. Tap to carry on.")
    case .waiting: return Text("The download is waiting. Tap to see why.")
    case .checking: return Text("Checking the download.")
    case .notEnoughSpace, .damaged, .failed: return Text("The download stopped. Tap to see why.")
    }
  }

  /// It polishes, while a new model may be on its way: nothing is asked of the person here.
  private var isUpToDate: Bool { choice.choice == .on && download.isUpdate }

  static func noKeyIsSaved() async -> Bool {
    let keys = PolishKeys(appGroup: appGroup)
    for company in CloudPolishProvider.allCases {
      if await keys.isSaved(for: company) { return false }
    }
    return true
  }
}

/// What EG-1 says on both its pages.
enum EG1Words {
  /// The company that still gets the words while EG-1 is not on, by name. It is what the keyboard
  /// goes by, so that no page says the words stay here while a key is polishing them.
  static var keyInUse: String? {
    PolishSettings(appGroup: appGroup)?.chosenModel?.provider.name
  }

  static func keeps(_ company: String) -> String {
    String(localized: "Your \(company) key keeps polishing until EG-1 is ready.")
  }

  static var notHere: String {
    keyInUse.map(keeps)
      ?? String(
        localized:
          "EG-1 is not on this iPhone yet. Until it is, your words are tidied, not polished.")
  }

  static var isOn: String {
    #if TESTER
      "EG-1 is on."
    #else
      String(localized: "EG-1 is on and sends nothing.")
    #endif
  }

  /// The two numbers that stand by every Download button.
  @MainActor static func sizes(_ model: Model) -> String {
    let downloaded = ModelDownload.size(model.downloadBytes)
    let installed = ModelDownload.size(model.installedBytes)
    return ModelDownload.eg1.allowsCellularData
      ? String(localized: "\(downloaded) download. Takes about \(installed) on this iPhone.")
      : String(
        localized: "\(downloaded) download, on Wi-Fi. Takes about \(installed) on this iPhone.")
  }

  static var untilReady: String {
    keyInUse.map(keeps)
      ?? String(localized: "Until EG-1 is ready, your words are tidied, not polished.")
  }

  static func couldNotStart(_ trouble: EG1Choice.Trouble) -> String {
    switch trouble {
    case .tidiedOnly:
      return String(
        localized: "EG-1 could not start on this iPhone, so your words are tidied, not polished.")
    case .keyPolishes(let provider):
      let company = provider.name
      return String(
        localized: "EG-1 could not start on this iPhone. Your \(company) key keeps polishing.")
    }
  }

  /// Where it polishes. The keyboard needs room for it that not every iPhone gives.
  static var whereItPolishes: String {
    UIDevice.hasActionButton
      ? String(
        localized:
          "It polishes what you dictate in the app, or with the Action button, Control Center or Shortcuts. The keyboard's own microphone does too on iPhones with room for it, and types tidied words on the others."
      )
      : String(
        localized:
          "It polishes what you dictate in the app, or with Control Center or Shortcuts. The keyboard's own microphone does too on iPhones with room for it, and types tidied words on the others."
      )
  }
}

/// EG-1's sign: the lips at rest, on a square as dark as the app at night.
struct EG1Mark: View {
  var body: some View {
    Lips()
      .frame(width: 32)
      .frame(width: 46, height: 46)
      .background(
        Color(Palette.colour(0x0D0B14)), in: .rect(cornerRadius: 12, style: .continuous)
      )
      .accessibilityHidden(true)
  }
}

/// A short word beside a name, as "Recommended".
struct Chip: View {
  let text: LocalizedStringKey

  var body: some View {
    Text(text)
      .font(.caption.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .foregroundStyle(Color(Palette.accent))
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(Color(Palette.tint), in: .capsule)
  }
}

/// What EG-1 does to one sentence. Both lines are what it really did, in the Simulator.
struct EG1Example: View {
  private static let said = String(
    localized: "um so we will meet on tuesday, no wednesday, to go over the budget")
  private static let written = String(
    localized: "So, we will meet on Wednesday to go over the budget.")

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      label("You say")
      Text(PastDictationView.marked(Self.said, written: Self.written))
      label("You get").padding(.top, 8)
      Text(verbatim: Self.written).fontWeight(.semibold)
    }
    .font(.subheadline)
    .foregroundStyle(Color(Palette.text))
    // In a list's row the sentences would be cut off with dots.
    .fixedSize(horizontal: false, vertical: true)
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(Palette.tint), in: .rect(cornerRadius: 16, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  private func label(_ words: LocalizedStringKey) -> some View {
    Text(words).font(.footnote.weight(.semibold)).foregroundStyle(Color(Palette.secondaryText))
  }
}

/// The seconds in which EG-1 makes itself ready.
struct EG1Preparing: View {
  var body: some View {
    HStack(spacing: 8) {
      ProgressView()
      Text("Getting EG-1 ready. This takes a moment.")
    }
    .accessibilityElement(children: .combine)
  }
}
