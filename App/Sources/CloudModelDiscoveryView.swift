import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

struct CloudModelDiscoveryView: View {
  let provider: CloudPolishProvider
  let setup: PolishSetup
  let isDraftKey: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        Task { await setup.checkKeyAndDiscoverModels() }
      } label: {
        HStack(spacing: 8) {
          if setup.discoveryState == .checking {
            ProgressView()
          }
          Text(buttonTitle)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Color(Palette.accent))
      .disabled(setup.discoveryState == .checking || setup.isChangingKey)

      if setup.discoveryState != .idle {
        statusLine
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var buttonTitle: LocalizedStringKey {
    isDraftKey ? "Verify before saving" : "Check key & refresh models"
  }

  @ViewBuilder private var statusLine: some View {
    switch setup.discoveryState {
    case .idle:
      EmptyView()
    case .checking:
      Text("Checking \(provider.name) key")
        .foregroundStyle(Color(Palette.secondaryText))
    case .ready(let count):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(Color(Palette.on))
          .accessibilityHidden(true)
        Text(readyMessage(count: count))
          .foregroundStyle(Color(Palette.secondaryText))
      }
    case .rejected:
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "exclamationmark.triangle.fill")
          .accessibilityHidden(true)
        Text("\(provider.name) rejected this key.")
      }
      .foregroundStyle(Color(Palette.problem))
    case .accessDenied:
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "exclamationmark.triangle.fill")
          .accessibilityHidden(true)
        Text("Permission required to list \(provider.name) models.")
      }
      .foregroundStyle(Color(Palette.problem))
    case .unreachable:
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "wifi.exclamationmark")
          .accessibilityHidden(true)
        Text("Could not reach \(provider.name).")
      }
      .foregroundStyle(Color(Palette.secondaryText))
    }
  }

  private func readyMessage(count: Int) -> String {
    if count == 0 {
      return String(localized: "No extra models found.")
    }
    if count == 1 {
      return String(localized: "1 model found.")
    }
    return String(localized: "\(count) models found.")
  }
}
