import EnviousWisprCore
import EnviousWisprDictation
import EnviousWisprEG1
import EnviousWisprModels
import SwiftUI

/// EG-1 offered on the first page, under Dictate: until the person says no, or takes it and dictates
/// with it. That page comes only after the first setup, finished or put off with "Not now".
struct EG1SetupCard: View {
  static let dismissedKey = "eg1.cardDismissed"

  /// Said no, chose something on the AI polish page, or dictated with EG-1: it does not come back.
  static func dismiss() {
    if ModelOffer.isOn { UserDefaults.standard.set(true, forKey: dismissedKey) }
  }

  @AppStorage(EG1SetupCard.dismissedKey) private var isDismissed = false
  /// Nil until the Keychain has answered. Whoever saved a key chose for themselves.
  @State private var hasNoKey: Bool?
  @Environment(\.dynamicTypeSize) private var textSize
  private let choice = OnDevicePolish.choice
  private let download = ModelDownload.eg1

  var body: some View {
    if ModelOffer.isOn, !isDismissed {
      if choice.choice != nil
        || (hasNoKey == true && PolishSettings(appGroup: appGroup)?.provider == nil)
      {
        card
      } else if hasNoKey == nil {
        // No space of its own while the Keychain answers.
        Color.clear.frame(height: 0).task { hasNoKey = await Self.noKeyIsSaved() }
      }
    }
  }

  private var card: some View {
    Card {
      header
      content
    }
    .announcing(ModelRows.announcement)
    .announcing(choice.choice == .on ? String(localized: "EG-1 is ready. Tap Dictate above.") : nil)
  }

  private var header: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        EG1Mark()
        title.fixedSize()
        Spacer(minLength: 8)
        Chip(text: "Optional")
      }
      VStack(alignment: .leading, spacing: 8) {
        // In the largest text the mark would only push the words down.
        if !textSize.isAccessibilitySize { EG1Mark() }
        title
        Chip(text: "Optional")
      }
    }
  }

  private var title: some View {
    Text("AI polish with EG-1").font(.headline).accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder private var content: some View {
    if choice.choice == nil {
      offer
    } else if let trouble = choice.trouble {
      ModelProblem(words: EG1Words.couldNotStart(trouble))
      Button("Try again") { Task { await choice.tryAgain() } }.buttonStyle(.second)
    } else {
      switch download.state {
      case .ready:
        if choice.choice == .on {
          Text("EG-1 is ready. Tap Dictate above.")
        } else {
          EG1Preparing()
        }
      case .notDownloaded:
        Text(EG1Words.notHere)
        Button("Download") { Task { await choice.choose() } }.buttonStyle(.second)
        cost
      default:
        ModelRows(
          whileComing: Text("You can go on. It turns on when it is ready."),
          whileStopped: Text(EG1Words.untilReady))
      }
    }
  }

  /// Neither button is filled: Dictate, above, is.
  @ViewBuilder private var offer: some View {
    Text("Turns loose speech into clean writing. Free, on your iPhone, with no key or account.")
      .foregroundStyle(Color(Palette.secondaryText))
    EG1Example()
    ButtonPair {
      Button("Not now") { isDismissed = true }.buttonStyle(.second)
    } main: {
      Button("Download") { Task { await choice.choose() } }.buttonStyle(.second)
    }
    cost
  }

  /// What a Download here fetches and takes, under its button.
  private var cost: some View {
    Text(footnote).font(.footnote).foregroundStyle(Color(Palette.secondaryText))
  }

  private var footnote: String {
    let works =
      UIDevice.hasActionButton
      ? String(
        localized:
          "Polishes what you dictate here, or with the Action button, Control Center or Shortcuts. The keyboard's own microphone types tidied text."
      )
      : String(
        localized:
          "Polishes what you dictate here, or with Control Center or Shortcuts. The keyboard's own microphone types tidied text."
      )
    return "\(EG1Words.sizes(download.model)) \(works)"
  }

  private static func noKeyIsSaved() async -> Bool {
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

  static var isOn: String { String(localized: "EG-1 is on and sends nothing.") }

  /// The two numbers that stand by every Download button.
  @MainActor static func sizes(_ model: Model) -> String {
    let downloaded = ModelDownload.size(model.downloadBytes)
    let installed = ModelDownload.size(model.installedBytes)
    return String(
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

  /// Where it polishes, which is everywhere but the keyboard's own microphone.
  static var whereItPolishes: String {
    UIDevice.hasActionButton
      ? String(
        localized:
          "It polishes what you dictate in the app, or with the Action button, Control Center or Shortcuts. The keyboard's own microphone types tidied text."
      )
      : String(
        localized:
          "It polishes what you dictate in the app, or with Control Center or Shortcuts. The keyboard's own microphone types tidied text."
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
