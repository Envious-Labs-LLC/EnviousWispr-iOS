import EnviousWisprCore
import SwiftUI

/// One size short of the largest, where a small iPhone would break "microphone".
private let largestWholeWord = DynamicTypeSize.accessibility4

/// What to do when something goes wrong, how to write to us, and what happens to a person's words.
/// Every sentence here is a promise: change it with the code it describes.
struct HelpView: View {
  @Environment(\.openURL) private var openURL
  @AppStorage(WhatsNewStore.lastSeenVersionKey) private var lastSeenVersion = ""
  @State private var isCopied = false
  @State private var didCopyDiagnostics = false
  @State private var isPreparingSupportInfo = false
  private let whatsNewStore = WhatsNewStore()

  private var hasUnreadWhatsNew: Bool {
    WhatsNewStore.hasUnread(currentVersion: Self.shortVersion, lastSeenVersion: lastSeenVersion)
  }

  private static let address = "hello@enviouswispr.com"

  private static let shortVersion: String =
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

  /// "0.1.0 (1)", as this build says.
  private static let version: String = {
    let info = Bundle.main.infoDictionary
    let number = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    return "\(number) (\(build))"
  }()

  #if targetEnvironment(simulator)
    /// Clears the seen What's New version once per launch when a UI test asks for a fresh badge.
    private static let resetWhatsNewIfAsked: Void = {
      if UserDefaults.standard.bool(forKey: "simulatorResetWhatsNew") {
        WhatsNewStore().reset()
      }
    }()
  #endif

  init() {
    #if targetEnvironment(simulator)
      _ = Self.resetWhatsNewIfAsked
    #endif
  }

  var body: some View {
    Form {
      troubles
      privacy
      writing
      about
    }
    .scrollContentBackground(.hidden)
    .background(Wall())
    .navigationTitle("Help and privacy")
    .navigationBarTitleDisplayMode(.inline)
    .announcing(
      isCopied
        ? String(localized: "Copied")
        : (didCopyDiagnostics ? String(localized: "Setup info copied") : nil)
    )
    .task(id: didCopyDiagnostics) {
      guard didCopyDiagnostics else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { didCopyDiagnostics = false }
    }
  }

  private var troubles: some View {
    Section {
      NavigationLink {
        SetupCheckView()
      } label: {
        HelpRow(symbol: "checkmark.shield", title: "Check setup")
      }
      .accessibilityIdentifier("Check setup")
      topic("The keyboard does not show up", symbol: "keyboard", opensSettings: true) {
        Text(
          "Tap Open Settings, then Keyboards. Turn on EnviousWispr, then turn on Allow Full Access and tap Allow. If Settings opens on its main page, tap Apps, then EnviousWispr. You can also add the keyboard in Settings under General, Keyboard, Keyboards."
        )
        Text(
          "In the app you are typing in, hold the globe key and choose EnviousWispr. If iOS goes back to its own keyboard, choose EnviousWispr again."
        )
        Text(
          "Password fields and some phone number fields use Apple's keyboard. Some apps allow only that one."
        )
      }
      topic("The microphone key does nothing", symbol: "mic.slash", opensSettings: true) {
        Text("Tap it and read the line above the keys.")
        Text(
          "If it asks for Full Access, turn on Allow Full Access in Settings. If it asks for the microphone, open EnviousWispr and tap Dictate. If it asks for your language, finish that step on Home."
        )
        Text(
          "If it still cannot record, tap Dictate on that page. Your words are copied, ready to paste."
        )
      }
      NavigationLink {
        BluetoothGuideView()
      } label: {
        HelpRow(symbol: "headphones", title: "Using Bluetooth earbuds")
      }
      .accessibilityIdentifier("Using Bluetooth earbuds")
    } header: {
      Text("If something goes wrong").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  private var writing: some View {
    Section {
      mail
      copyDiagnosticsButton
      // For someone whose iPhone has no mail app set up.
      // One line, shrunk to fit: at the largest text iOS would split it with hyphens of its own.
      Text(verbatim: Self.address)
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .textSelection(.enabled)
    } header: {
      Text("Write to us").quiet()
    } footer: {
      Text(
        "Includes only app version, iPhone model, iOS version, and setup status. Never your words or keys."
      ).quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// A new message pre-filled with strictly non-PII setup status collected on tap.
  private var mail: some View {
    Button {
      runSupportAction { info in
        if let url = info.mailtoURL(to: Self.address) {
          openURL(url)
        }
      }
    } label: {
      HStack {
        Text("Email us")
          .foregroundStyle(Color(Palette.accent))
        Spacer(minLength: 8)
        Image(systemName: "arrow.up.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.secondaryText))
          .accessibilityHidden(true)
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .disabled(isPreparingSupportInfo)
    .accessibilityIdentifier("Email us")
  }

  private var copyDiagnosticsButton: some View {
    Button {
      runSupportAction { info in
        UIPasteboard.general.string = info.formattedSummary
        didCopyDiagnostics = true
      }
    } label: {
      HStack {
        Text(didCopyDiagnostics ? "Setup info copied" : "Copy setup info")
          .foregroundStyle(Color(Palette.accent))
        Spacer(minLength: 8)
        Image(systemName: didCopyDiagnostics ? "checkmark" : "doc.on.doc")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .accessibilityHidden(true)
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .disabled(isPreparingSupportInfo)
    .accessibilityIdentifier("Copy setup info")
  }

  private func runSupportAction(_ action: @escaping @MainActor (SupportDiagnostics) -> Void) {
    guard !isPreparingSupportInfo else { return }
    isPreparingSupportInfo = true
    Task { @MainActor in
      defer { isPreparingSupportInfo = false }
      let info = await SupportDiagnosticsCollector.collect()
      action(info)
    }
  }

  private static let moreAboutYourKey = String(
    localized:
      "The app names the company or server and asks you once before it sends any text there. \u{201C}Polish again\u{201D} sends an older dictation in the same way. The text in your snippets is not sent. iOS can keep a saved key after you delete the app, so remove it first."
  )

  private var privacy: some View {
    Section {
      topic("Your audio", symbol: "waveform") {
        Text(
          "Your audio is turned into text on this iPhone and is never sent anywhere. The recording is deleted when the finished dictation goes into your history, or when you cancel while recording. If something goes wrong, it can be kept so that you can try again from Home. Failed recordings are cleared once they are seven days old, the next time the app or keyboard cleans up. A recording whose words still wait to be typed, or one that was interrupted, can stay longer."
        )
      }
      topic("What you type", symbol: "character.cursor.ibeam") {
        Text(
          "The keyboard keeps no record of what you type and does not send it to us. What it does save is under \u{201C}Words it learns\u{201D}."
        )
        Text(
          "It reads the text around the cursor, and any text you have selected, to correct and suggest words, to spell names the way they are written there, to lay out a letter's greeting and sign-off, and to fit your dictated words into your sentence. This happens on this iPhone, and that text is not sent to a company or self-hosted server that polishes."
        )
        Text(
          "For suggestions it also uses a word list that iOS gives keyboards, which can include names from your contacts. The app does not ask for access to your contacts."
        )
      }
      topic("Words it learns", symbol: "character.book.closed") {
        Text(
          "With Full Access and \u{201C}Learn words I fix\u{201D} on, when you correct a name or similar word the keyboard typed from your voice, it can save your spelling, and what was heard, to your dictionary on this iPhone. It tells you when it does, with Undo. After two Undos of the same fix it is not learned again. You can turn \u{201C}Words it learns\u{201D} off or reset learned blocks in Settings, and you can delete any word in Dictionary. A short note of some corrections and Undos stays on this iPhone until you reset learned blocks or delete the app."
        )
        Text(
          "If a company or self-hosted server polishes your text, the dictionary entries that match a dictation go with it, with the spellings saved under \u{201C}Heard as\u{201D}."
        )
      }
      topic("Your dictations", symbol: "text.bubble") {
        Text(
          "Your dictations, dictionary and snippets are kept on this iPhone until you delete them in the app or delete the app. If you back up your iPhone, the backup can include their text. EnviousWispr asks iOS to leave your recordings out."
        )
        #if TESTER
          Text(verbatim: TesterWords.dictations)
        #endif
      }
      topic("AI polish", symbol: "sparkles") {
        if ModelOffer.isOn {
          #if TESTER
            Text(verbatim: TesterWords.polish)
          #else
            Text(
              "Off until you choose one. EG-1 is our own model and runs on your iPhone: the words it polishes are not sent anywhere. If a company was already polishing with your own key, it goes on until EG-1 is ready."
            )
          #endif
          Text(EG1Words.whereItPolishes)
          Text(
            "With your own key, \(PolishView.whatGoes(to: String(localized: "the company you chose"))) Very short dictations are not polished. The company handles the text under its own terms. Your key stays in this iPhone's Keychain and goes only to that company. You can turn it off at any time."
          )
          Text(
            "With a self-hosted Ollama or OpenAI-compatible server you choose, \(PolishView.whatGoes(to: String(localized: "that server address"))) Nothing goes to Envious Labs. Any optional key stays in this iPhone's Keychain and goes only to that address. Plain HTTP works only on your local network, which needs Local Network access in iOS Settings; remote servers require HTTPS."
          )
          Text(
            Self.moreAboutYourKey
          )
        } else {
          Text(
            "Off until you turn it on with your own key. Then \(PolishView.whatGoes(to: String(localized: "the company you chose"))) Very short dictations are not polished. The company handles the text under its own terms. Your key stays in this iPhone's Keychain and goes only to that company. You can turn it off at any time."
          )
          Text(
            "With a self-hosted Ollama or OpenAI-compatible server you choose, \(PolishView.whatGoes(to: String(localized: "that server address"))) Nothing goes to Envious Labs. Any optional key stays in this iPhone's Keychain and goes only to that address. Plain HTTP works only on your local network, which needs Local Network access in iOS Settings; remote servers require HTTPS."
          )
          Text(
            Self.moreAboutYourKey
          )
        }
      }
      topic("Full Access", symbol: "lock.open") {
        Text(
          "iOS needs Allow Full Access before a keyboard can record, vibrate the keys, save your dictations for the app or use AI polish. It is never used to send what you type, except that a word the keyboard learns goes, like any dictionary word, with a matching dictation to a company or self-hosted server that polishes. Typing works without it, and so does Dictate in the app."
        )
        #if TESTER
          Text(verbatim: TesterWords.fullAccess)
        #endif
      }
      topic("Envious Labs", symbol: "building.2") {
        #if TESTER
          Text(verbatim: TesterWords.enviousLabs)
          if let code = DeviceID.code {
            Text(verbatim: "Tester code: \(code)").textSelection(.enabled)
          }
        #else
          if ModelOffer.isOn {
            Text(
              "We do not receive what you say or type. The app has no ads and no tracking. If you download EG-1, your iPhone fetches it from our server, which Cloudflare runs. As with any download, your IP address can be seen there. If you email us, we get what you write."
            )
          } else {
            Text(
              "The app has no ads and no tracking. It sends nothing to us. If you email us, we get what you write."
            )
          }
        #endif
        Text(
          "Apple can give us reports, such as crashes, if you agreed in iOS to share them with app developers or if you test the app with TestFlight."
        )
      }
      policy
    } header: {
      Text("Privacy").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  private var about: some View {
    Section {
      link("Source code", to: "https://github.com/Envious-Labs-LLC/EnviousWispr-iOS")
      NavigationLink {
        WhatsNewView(version: Self.shortVersion, store: whatsNewStore)
      } label: {
        HelpRow(symbol: "gift", title: "What's new", badge: hasUnreadWhatsNew ? "New" : nil)
      }
      .accessibilityIdentifier("What's new")
      Button {
        UIPasteboard.general.string = "EnviousWispr \(Self.version)"
        isCopied = true
      } label: {
        LabeledContent {
          (isCopied ? Text("Copied") : Text("Copy")).foregroundStyle(Color(Palette.accent))
        } label: {
          Text("Version \(Self.version)").foregroundStyle(Color(Palette.text))
        }
      }
    } header: {
      Text("About").quiet()
    } footer: {
      KeyboardMemoryLine()
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// A link out, drawn like the topics above it.
  private var policy: some View {
    URL(string: "https://enviouswispr.com/privacy-policy/").map { address in
      Link(destination: address) {
        HStack {
          HelpRow(symbol: "hand.raised", title: "Privacy policy")
          Spacer()
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            // As iOS draws the arrows of the rows above.
            .foregroundStyle(Color(uiColor: .tertiaryLabel))
            .accessibilityHidden(true)
        }
      }
    }
  }

  private func topic(
    _ title: LocalizedStringKey, symbol: String, opensSettings: Bool = false,
    @ViewBuilder detail: @escaping () -> some View
  ) -> some View {
    NavigationLink {
      HelpTopicView(title: title, opensSettings: opensSettings, detail: detail)
    } label: {
      HelpRow(symbol: symbol, title: title)
    }
  }

  private func link(_ title: LocalizedStringKey, to address: String) -> some View {
    URL(string: address).map { Link(title, destination: $0) }
  }
}

private struct HelpRow: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let symbol: String
  let title: LocalizedStringKey
  var badge: LocalizedStringKey? = nil

  var body: some View {
    HStack(spacing: CardSymbol.gap) {
      if CardSymbol.inset(in: textSize) > 0 { CardSymbol(name: symbol) }
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 6) {
          titleText
          if let badge {
            Chip(text: badge)
              .fixedSize()
              .dynamicTypeSize(...largestWholeWord)
          }
        }
      } else {
        titleText
        if let badge {
          Spacer(minLength: 8)
          Chip(text: badge)
            .fixedSize()
            .dynamicTypeSize(...largestWholeWord)
        }
      }
    }
    .frame(minHeight: 44)
  }

  private var titleText: some View {
    Text(title)
      // Named here, or the row's own font ignores the limit below.
      .font(.body)
      .foregroundStyle(Color(Palette.text))
      .dynamicTypeSize(...largestWholeWord)
  }
}

/// One thing that can go wrong, or one thing about a person's words.
private struct HelpTopicView<Detail: View>: View {
  @Environment(\.openURL) private var openURL
  let title: LocalizedStringKey
  let opensSettings: Bool
  @ViewBuilder let detail: () -> Detail

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text(title)
          .font(.headline(23, like: .title2))
          .dynamicTypeSize(...largestWholeWord)
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 18)
        Card(spacing: 12) { detail() }
        if opensSettings {
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
          }
          .buttonStyle(.main)
        }
      }
      .padding(16)
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
  }
}

#Preview { NavigationStack { HelpView() } }
