import EnviousWisprCore
import EnviousWisprDictation

extension CloudPolishProvider {
  var name: String {
    switch self {
    case .openAI: "OpenAI"
    case .gemini: "Gemini"
    case .claude: "Claude"
    case .selfHosted: "Self-hosted"
    }
  }
}

extension SelfHostedAPIStyle {
  var displayName: String {
    switch self {
    case .openAICompatible: String(localized: "OpenAI-compatible")
    case .ollama: "Ollama"
    }
  }
}

extension SelfHostedEndpointValidationError {
  var explanation: String {
    switch self {
    case .empty:
      String(localized: "Enter your server address.")
    case .invalidURL, .missingHost:
      String(localized: "Enter a valid http:// or https:// server address.")
    case .unsupportedScheme:
      String(localized: "Address must start with http:// or https://.")
    case .userinfoNotAllowed:
      String(localized: "Remove the username or password from the address.")
    case .queryOrFragmentNotAllowed:
      String(localized: "Remove query parameters or # fragments from the address.")
    case .unspecifiedAddressNotAllowed:
      String(localized: "0.0.0.0 and :: are not valid server addresses.")
    case .httpNotAllowedForRemoteHost:
      String(
        localized:
          "Use https:// for Tailscale or remote servers. Plain http:// is allowed only on your local network."
      )
    }
  }
}

extension PolishProblem {
  /// What happened and, where the person can do something about it, what. Short enough for the
  /// strip above the keys.
  var explanation: String {
    guard case .company(let provider) = source else {
      return reason == .timedOut
        ? String(localized: "EG-1 took too long.") : String(localized: "EG-1 was not ready.")
    }
    let name = provider.name
    return switch reason {
    case .apiKeyMissing:
      provider == .selfHosted
        ? String(localized: "Check your Self-hosted settings in EnviousWispr.")
        : String(localized: "Add your \(name) key in EnviousWispr.")
    case .apiKeyUnreadable:
      String(localized: "Add your \(name) key in EnviousWispr.")
    case .apiKeyRejected:
      String(localized: "\(name) rejected your key. Replace it in EnviousWispr.")
    case .accessDenied: String(localized: "\(name) denied access. Check your account there.")
    case .outOfCredits: String(localized: "Your \(name) account is out of credits.")
    case .rateLimited: String(localized: "You reached a \(name) limit. Try again in a moment.")
    case .modelUnavailable, .badRequest, .invalidConfiguration:
      provider == .selfHosted
        ? String(localized: "Check your Self-hosted server and model in EnviousWispr.")
        : String(localized: "Choose another \(name) model in EnviousWispr.")
    case .inputTooLong: String(localized: "That was too long for this \(name) model.")
    case .contentBlocked: String(localized: "\(name) blocked this text.")
    case .timedOut: String(localized: "\(name) did not answer in time.")
    case .networkError:
      provider == .selfHosted
        ? String(localized: "Could not reach your server. Check Local Network access in Settings.")
        : String(localized: "Could not reach \(name).")
    case .redirectBlocked, .invalidResponse:
      String(localized: "Could not reach \(name).")
    case .providerServerError: String(localized: "\(name) is having problems right now.")
    case .outputRejected:
      String(localized: "The answer changed what you said, so it was not used. Try again.")
    case .emptyResponse, .outputTruncated, .emptyInput, .cancelled:
      String(localized: "\(name) sent no usable text.")
    }
  }
}
