import EnviousWisprCore
import EnviousWisprDictation

/// The folder, settings and Keychain the app and the keyboard share.
let appGroup = "group.com.enviouswispr.ios"

extension CloudPolishProvider {
  var name: String {
    switch self {
    case .openAI: "OpenAI"
    case .gemini: "Gemini"
    case .claude: "Claude"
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
    case .apiKeyMissing, .apiKeyUnreadable:
      String(localized: "Add your \(name) key in EnviousWispr.")
    case .apiKeyRejected:
      String(localized: "\(name) rejected your key. Replace it in EnviousWispr.")
    case .accessDenied: String(localized: "\(name) denied access. Check your account there.")
    case .outOfCredits: String(localized: "Your \(name) account is out of credits.")
    case .rateLimited: String(localized: "You reached a \(name) limit. Try again in a moment.")
    case .modelUnavailable, .badRequest, .invalidConfiguration:
      String(localized: "Choose another \(name) model in EnviousWispr.")
    case .inputTooLong: String(localized: "That was too long for this \(name) model.")
    case .contentBlocked: String(localized: "\(name) blocked this text.")
    case .timedOut: String(localized: "\(name) did not answer in time.")
    case .networkError, .redirectBlocked, .invalidResponse:
      String(localized: "Could not reach \(name).")
    case .providerServerError: String(localized: "\(name) is having problems right now.")
    case .outputRejected:
      String(localized: "The answer changed what you said, so it was not used. Try again.")
    case .emptyResponse, .outputTruncated, .emptyInput, .cancelled:
      String(localized: "\(name) sent no usable text.")
    }
  }
}
