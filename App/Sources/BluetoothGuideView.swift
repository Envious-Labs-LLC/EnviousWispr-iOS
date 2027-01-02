import SwiftUI

/// Practical tips for dictating with Bluetooth earbuds on iPhone.
struct BluetoothGuideView: View {
  @Environment(\.dynamicTypeSize) private var textSize

  private static let tips: [Tip] = [
    Tip(
      symbol: "clock",
      title: "Wait a beat after tapping Dictate",
      body:
        "Bluetooth mics take a moment to wake up. Pause briefly before speaking so your first words are not cut off."
    ),
    Tip(
      symbol: "lock.open",
      title: "Allow Full Access for keyboard dictation",
      body:
        "iOS needs Full Access for the keyboard mic and Bluetooth. Turn it on in Settings, or dictate from the app."
    ),
    Tip(
      symbol: "mic",
      title: "Choose your mic in Settings",
      body:
        "Open Settings, then Microphone to pick your earbuds for app, Action button, Control Center, and widget recordings. Keyboard dictation always follows iOS's active microphone."
    ),
    Tip(
      symbol: "music.note",
      title: "When music is playing",
      body:
        "In Settings, use Other audio while dictating for recordings started from the app, Action button, Control Center, or a widget. When another app is on screen, audio may keep playing."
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
      .screenScrollPadding()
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
