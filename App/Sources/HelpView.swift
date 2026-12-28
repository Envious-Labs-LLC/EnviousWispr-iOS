import SwiftUI

/// One size short of the largest, where a small iPhone would break "microphone".
private let largestWholeWord = DynamicTypeSize.accessibility4

/// What to do when something goes wrong, how to write to us, and what happens to a person's words.
/// Every sentence here is a promise: change it with the code it describes.
struct HelpView: View {
  @Environment(\.openURL) private var openURL
  @State private var isCopied = false

  private static let address = "hello@enviouswispr.com"

  /// "0.1.0 (1)", as this build says.
  private static let version: String = {
    let info = Bundle.main.infoDictionary
    let number = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    return "\(number) (\(build))"
  }()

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
    .announcing(isCopied ? String(localized: "Copied") : nil)
  }

  private var troubles: some View {
    Section {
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
    } header: {
      Text("If something goes wrong").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  private var writing: some View {
    Section {
      mail
      // For someone whose iPhone has no mail app set up.
      // One line, shrunk to fit: at the largest text iOS would split it with hyphens of its own.
      Text(verbatim: Self.address)
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .textSelection(.enabled)
    } header: {
      Text("Write to us").quiet()
    } footer: {
      Text("The app attaches nothing. It only puts its name and version in the subject.").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  /// A new message with nothing in it but where it goes and which app it is about.
  private var mail: some View {
    var message = URLComponents()
    message.scheme = "mailto"
    message.path = Self.address
    message.queryItems = [
      URLQueryItem(name: "subject", value: "EnviousWispr iPhone \(Self.version)")
    ]
    return message.url.map { Link("Email us", destination: $0) }
  }

  private var privacy: some View {
    Section {
      topic("Your audio", symbol: "waveform") {
        Text(
          "Your audio is turned into text on this iPhone and is never sent anywhere. The recording is deleted once your words are inserted or put away. If they could not be written, it is kept so that you can try again from Home. Failed recordings older than seven days are cleared the next time the app looks for them."
        )
      }
      topic("What you type", symbol: "character.cursor.ibeam") {
        Text(
          "The keyboard does not save or send what you type, apart from the words it learns, below."
        )
        Text(
          "As your dictated words are typed, the keyboard reads the text around the cursor, to spell names the way they are written there, to lay out a letter's greeting and sign-off, and to fit the words into a sentence you have started. What it reads stays on this iPhone. It is not saved, and it is not sent to a company that polishes."
        )
      }
      topic("Words it learns", symbol: "character.book.closed") {
        Text(
          "With Full Access, when you correct a name the keyboard typed from your voice, it saves your spelling, and what was heard, on this iPhone and shows you, with Undo. After two Undos of the same fix it is not learned again. You can delete a word in Dictionary. If a company polishes your text, the dictionary entries that match a dictation go with it, with the spellings saved under \u{201C}Heard as\u{201D}."
        )
      }
      topic("Your dictations", symbol: "text.bubble") {
        Text(
          "Your dictations are kept on this iPhone. If you back it up, the backup includes their text and your dictionary. EnviousWispr asks iOS to leave your recordings out. You can delete dictations on Home."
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
              "Off until you choose one. EG-1 is our own model and runs on your iPhone: your words are not sent anywhere."
            )
          #endif
          Text(EG1Words.whereItPolishes)
          Text(
            "With your own key, \(PolishView.whatGoes(to: String(localized: "the company you chose"))) Very short dictations are not polished. The company handles the text under its own terms. Your key stays in this iPhone's Keychain and goes only to that company. You can turn it off at any time."
          )
        } else {
          Text(
            "Off until you turn it on with your own key. Then \(PolishView.whatGoes(to: String(localized: "the company you chose"))) Very short dictations are not polished. The company handles the text under its own terms. Your key stays in this iPhone's Keychain and goes only to that company. You can turn it off at any time."
          )
        }
      }
      topic("Full Access", symbol: "lock.open") {
        Text(
          "iOS needs Allow Full Access before a keyboard can record, vibrate the keys, save your dictations for the app or use AI polish. It is never used to send what you type, except that a word the keyboard learns goes, like any dictionary word, with a matching dictation to a company that polishes. Typing works without it, and so does Dictate in the app."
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
              "The app has no ads and no tracking. If you download EG-1, your iPhone fetches it from our server. Nothing you say or type goes with it. If you email us, we get what you write."
            )
          } else {
            Text(
              "The app has no ads and no tracking. It sends nothing to us. If you email us, we get what you write."
            )
          }
        #endif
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

  var body: some View {
    HStack(spacing: CardSymbol.gap) {
      if CardSymbol.inset(in: textSize) > 0 { CardSymbol(name: symbol) }
      Text(title)
        // Named here, or the row's own font ignores the limit below.
        .font(.body)
        .foregroundStyle(Color(Palette.text))
        .dynamicTypeSize(...largestWholeWord)
    }
    .frame(minHeight: 44)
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
