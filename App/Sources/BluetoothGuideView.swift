import SwiftUI

/// Practical tips for dictating with Bluetooth earbuds on iPhone.
struct BluetoothGuideView: View {
  @Environment(\.dynamicTypeSize) private var textSize

  private static let tips: [Tip] = [
    Tip(
      symbol: "clock",
      title: "Wait a beat after tapping Dictate",
      body:
        "Bluetooth earbuds take a moment to switch their microphone on. Pause briefly before you start speaking so your first words are not cut off."
    ),
    Tip(
      symbol: "lock.open",
      title: "Allow Full Access for keyboard dictation",
      body:
        "iOS blocks keyboard microphone access and Bluetooth audio routing without Full Access. Turn on Allow Full Access in Settings, or tap Dictate in the EnviousWispr app instead."
    ),
    Tip(
      symbol: "speaker.wave.2",
      title: "Pick your mic in Control Center",
      body:
        "Start a dictation in EnviousWispr, then open Control Center and tap EnviousWispr Controls. If Audio Input appears, tap the current device and choose your earbuds."
    ),
    Tip(
      symbol: "music.note",
      title: "When music is playing",
      body:
        "Dictation pauses music or podcasts while you speak and resumes them when you finish. If another app is on screen and keeps playing, EnviousWispr records alongside it."
    ),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(Self.tips) { tip in
          Card(spacing: 8) {
            HStack(alignment: .top, spacing: CardSymbol.gap) {
              if CardSymbol.inset(in: textSize) > 0 {
                CardSymbol(name: tip.symbol)
              }
              VStack(alignment: .leading, spacing: 4) {
                Text(tip.title)
                  .font(.headline)
                  .foregroundStyle(Color(Palette.text))
                  .accessibilityAddTraits(.isHeader)
                Text(tip.body)
                  .font(.subheadline)
                  .foregroundStyle(Color(Palette.secondaryText))
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }
          .accessibilityElement(children: .combine)
        }
      }
      .padding(16)
    }
    .dynamicTypeSize(...DynamicTypeSize.accessibility4)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Using Bluetooth earbuds")
    .navigationBarTitleDisplayMode(.inline)
  }

  private struct Tip: Identifiable {
    let symbol: String
    let title: LocalizedStringKey
    let body: LocalizedStringKey
    var id: String { symbol }
  }
}

#Preview { NavigationStack { BluetoothGuideView() } }
