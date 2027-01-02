import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Reminds the person on Home when an AI polish setup was started or lost its key, or when the
/// Keychain item cannot be read right now. Never stacked alongside `NextStep`.
struct PolishSetupBanner: View {
  let status: PolishSetup.SetupStatus
  let openPolish: () -> Void
  let onDismiss: () -> Void

  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if let message {
      StepRow(symbol: "sparkles", title: Text(message)) {
        if textSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 0) {
            primaryAction
            dismissAction
          }
        } else {
          HStack(spacing: 16) {
            primaryAction
            dismissAction
          }
        }
      }
      .cardListRow()
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("polish setup banner")
    }
  }

  private var primaryAction: some View {
    Button(action: openPolish) {
      Text(isUnreadable ? "Open AI polish" : "Finish")
        .foregroundStyle(Color(Palette.accent))
        .multilineTextAlignment(.leading)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .fontWeight(.semibold)
  }

  private var dismissAction: some View {
    Button(action: onDismiss) {
      Text("Dismiss")
        .foregroundStyle(Color(Palette.secondaryText))
        .multilineTextAlignment(.leading)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .fontWeight(.semibold)
  }

  private var isUnreadable: Bool { status.unreadable != nil }

  private var message: String? {
    if let incomplete = status.incomplete {
      let name = incomplete.provider.name
      return String(localized: "Finish \(name) setup to polish your dictations.")
    }
    if let unreadable = status.unreadable {
      let name = unreadable.provider.name
      return String(
        localized: "Your \(name) key could not be read from this iPhone's Keychain right now.")
    }
    return nil
  }
}
