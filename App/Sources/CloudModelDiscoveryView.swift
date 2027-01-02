import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

struct CloudModelDiscoveryView: View {
  let provider: CloudPolishProvider
  let setup: PolishSetup
  let isDraftKey: Bool
  @Environment(\.openURL) private var openURL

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
    if provider == .selfHosted {
      return "Fetch models"
    }
    return isDraftKey ? "Verify before saving" : "Check key & refresh models"
  }

  private var isLocalSelfHosted: Bool {
    guard provider == .selfHosted else { return false }
    if let saved = setup.savedSelfHostedConfig {
      return SelfHostedEndpointValidator.isLocalNetworkURL(saved.endpointURL)
    }
    if case .success(let draftURL) = SelfHostedEndpointValidator.validate(
      setup.selfHostedEndpointInput)
    {
      return SelfHostedEndpointValidator.isLocalNetworkURL(draftURL)
    }
    return false
  }

  @ViewBuilder private var statusLine: some View {
    switch setup.discoveryState {
    case .idle:
      EmptyView()
    case .checking:
      Text(provider == .selfHosted ? "Fetching models" : "Checking \(provider.name) key")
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
        Text(
          provider == .selfHosted
            ? "Server rejected the API key."
            : "\(provider.name) rejected this key."
        )
      }
      .foregroundStyle(Color(Palette.problem))
    case .accessDenied:
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "exclamationmark.triangle.fill")
          .accessibilityHidden(true)
        Text(
          provider == .selfHosted
            ? "Server denied access."
            : "Permission required to list \(provider.name) models."
        )
      }
      .foregroundStyle(Color(Palette.problem))
    case .unreachable:
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Image(systemName: "wifi.exclamationmark")
            .accessibilityHidden(true)
          Text(unreachableMessage)
        }
        .foregroundStyle(Color(Palette.secondaryText))

        if isLocalSelfHosted {
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              openURL(url)
            }
          }
          .buttonStyle(.borderless)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color(Palette.accent))
          .frame(minHeight: 44, alignment: .leading)
          .contentShape(.rect)
        }
      }
    }
  }

  private var unreachableMessage: String {
    if isLocalSelfHosted {
      return String(
        localized:
          "Could not reach server. Check that it is running and allow Local Network access in Settings."
      )
    }
    if provider == .selfHosted {
      return String(localized: "Could not reach server.")
    }
    return String(localized: "Could not reach \(provider.name).")
  }

  private func readyMessage(count: Int) -> String {
    if count == 0 {
      return provider == .selfHosted
        ? String(localized: "No models found.")
        : String(localized: "No extra models found.")
    }
    if count == 1 {
      return String(localized: "1 model found.")
    }
    return String(localized: "\(count) models found.")
  }
}
