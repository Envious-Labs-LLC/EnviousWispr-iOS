import SwiftUI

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
      writing
      privacy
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
      topic("The keyboard does not show up") {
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
      topic("The microphone key does nothing") {
        Text("Tap it and read the line above the keys.")
        Text(
          "If it asks for Full Access, turn on Allow Full Access in Settings. If it asks for the microphone or your language, open EnviousWispr and finish that step on its first page."
        )
        Text(
          "If it still cannot record, tap Dictate on that page. Your words are copied, ready to paste."
        )
      }
      topic("Words from the Action button or Control Center did not appear") {
        Text(
          "If our keyboard stays open in the same box while you dictate with the Action button or Control Center, your words appear there. Otherwise they wait behind Insert."
        )
      }
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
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
      topic("Your audio") {
        Text(
          "Your audio is turned into text on this iPhone and is never sent anywhere. The recording is deleted once your words are inserted or put away. If they could not be written, it is kept so that you can try again from History. Failed recordings older than seven days are cleared the next time the app looks for them."
        )
      }
      topic("What you type") {
        Text("The keyboard does not save or send what you type.")
      }
      topic("Your dictations") {
        Text(
          "Your dictations are kept on this iPhone. If you back it up, the backup includes their text and your dictionary. EnviousWispr asks iOS to leave your recordings out. You can delete dictations in History."
        )
      }
      topic("AI polish") {
        Text(
          "Off until you turn it on with your own key. Then the text of each dictation, except very short ones, goes straight from this iPhone to the company you chose, with the words from your dictionary that look or sound like something in it. Your audio is never sent. The company handles the text under its own terms. Your key stays in this iPhone's Keychain and goes only to that company. You can turn it off at any time."
        )
      }
      topic("Full Access") {
        Text(
          "iOS needs Allow Full Access before a keyboard can record, vibrate the keys, save your dictations for the app or use AI polish. It is never used to send what you type. Typing works without it, and so does Dictate in the app."
        )
      }
      topic("Envious Labs") {
        if ModelOffer.isOn {
          Text(
            "The app has no ads and no tracking. If you download EG-1, your iPhone fetches it from our server. Nothing you say or type goes with it. If you email us, we get what you write."
          )
        } else {
          Text(
            "The app has no ads and no tracking. It sends nothing to us. If you email us, we get what you write."
          )
        }
      }
      link("Privacy policy", to: "https://enviouswispr.com/privacy-policy/")
    } header: {
      Text("Privacy").quiet()
    }
    .listRowBackground(Color(Palette.surface))
  }

  private var about: some View {
    Section {
      link("Source code", to: "https://github.com/Envious-Labs-LLC/EnviousWispr-iOS")
      NavigationLink("Acknowledgements") { AcknowledgementsView() }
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
    }
    .listRowBackground(Color(Palette.surface))
  }

  private func topic(_ title: LocalizedStringKey, @ViewBuilder detail: () -> some View) -> some View
  {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      detail().font(.subheadline).foregroundStyle(Color(Palette.secondaryText))
    }
    .padding(.vertical, 4)
  }

  private func link(_ title: LocalizedStringKey, to address: String) -> some View {
    URL(string: address).map { Link(title, destination: $0) }
  }
}

#Preview { NavigationStack { HelpView() } }
