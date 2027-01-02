import Foundation

/// Kind of feedback a person is sending from the app.
public enum FeedbackCategory: String, Codable, CaseIterable, Identifiable, Sendable {
  case bug
  case feature
  case general

  public var id: String { rawValue }

  public var displayTitle: String {
    switch self {
    case .bug: String(localized: "Bug report", bundle: .module)
    case .feature: String(localized: "Feature request", bundle: .module)
    case .general: String(localized: "General", bundle: .module)
    }
  }
}

/// Optional remote feedback endpoint configuration.
/// Defaults to `nil` on public builds; App Store delivery without an endpoint uses OS Mail or Copy.
public struct FeedbackDestination: Equatable, Sendable {
  public static let defaultSupportEmail = "hello@enviouswispr.com"
  public static let configured: FeedbackDestination? = nil

  public let endpointURL: URL
  public let headers: [String: String]

  public init(endpointURL: URL, headers: [String: String] = [:]) {
    self.endpointURL = endpointURL
    self.headers = headers
  }
}

/// Local editable draft persisted across composer close/reopen.
public struct FeedbackDraft: Codable, Equatable, Sendable {
  public var category: FeedbackCategory
  public var message: String
  public var replyEmail: String
  public var includeDiagnostics: Bool
  public var updatedAt: Date

  public init(
    category: FeedbackCategory = .bug,
    message: String = "",
    replyEmail: String = "",
    includeDiagnostics: Bool = true,
    updatedAt: Date = Date()
  ) {
    self.category = category
    self.message = message
    self.replyEmail = replyEmail
    self.includeDiagnostics = includeDiagnostics
    self.updatedAt = Date(timeIntervalSince1970: floor(updatedAt.timeIntervalSince1970))
  }

  public var isEmpty: Bool {
    message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && replyEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

/// Validated feedback payload ready for mail/clipboard handoff or optional outbox queuing.
/// Never stores audio, dictated text, polished text, API keys, custom words, or filenames.
public struct FeedbackSubmissionPayload: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let createdAt: Date
  public let category: FeedbackCategory
  public let message: String
  public let replyEmail: String?
  public let diagnosticsSummary: String?

  public init(
    id: UUID = UUID(),
    createdAt: Date = Date(),
    category: FeedbackCategory,
    message: String,
    replyEmail: String? = nil,
    diagnosticsSummary: String? = nil
  ) {
    self.id = id
    self.createdAt = createdAt
    self.category = category
    self.message = message
    self.replyEmail = replyEmail
    self.diagnosticsSummary = diagnosticsSummary
  }

  public var mailSubject: String {
    String(localized: "EnviousWispr iPhone: \(category.displayTitle)", bundle: .module)
  }

  public var formattedText: String {
    var sections: [String] = [
      String(localized: "Category: \(category.displayTitle)", bundle: .module),
      "",
      message,
    ]
    if let replyEmail, !replyEmail.isEmpty {
      sections.append("")
      sections.append(String(localized: "Reply email: \(replyEmail)", bundle: .module))
    }
    if let diagnosticsSummary, !diagnosticsSummary.isEmpty {
      sections.append("")
      sections.append("---")
      sections.append(diagnosticsSummary)
    }
    return sections.joined(separator: "\n")
  }

  public func mailtoURL(to address: String = FeedbackDestination.defaultSupportEmail) -> URL? {
    let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedAddress.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = "mailto"
    components.path = trimmedAddress
    components.queryItems = [
      URLQueryItem(name: "subject", value: mailSubject),
      URLQueryItem(name: "body", value: formattedText),
    ]
    return components.url
  }
}

public enum FeedbackValidationError: Error, Equatable, Sendable {
  case emptyMessage
  case messageTooLong(count: Int, limit: Int)
  case containsPossibleAPIKey(prefix: String)
  case invalidEmail
}

/// Validates user-entered feedback text and optional reply email before sending or exporting.
public enum FeedbackValidation {
  public static let maxMessageGraphemes = 4_000
  public static let blockedAPIKeyPrefixes = ["sk-ant-", "sk-", "AIza"]

  public static func graphemeCount(_ text: String) -> Int {
    text.trimmingCharacters(in: .whitespacesAndNewlines).count
  }

  public static func detectBlockedAPIKeyPrefix(in text: String) -> String? {
    for prefix in blockedAPIKeyPrefixes {
      if matchesTokenPrefix(prefix, in: text) {
        return prefix
      }
    }
    return nil
  }

  public static func validate(
    category: FeedbackCategory,
    message: String,
    replyEmail: String,
    diagnosticsSummary: String?,
    id: UUID = UUID(),
    createdAt: Date = Date()
  ) -> Result<FeedbackSubmissionPayload, FeedbackValidationError> {
    let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedMessage.isEmpty else {
      return .failure(.emptyMessage)
    }

    let count = trimmedMessage.count
    if count > maxMessageGraphemes {
      return .failure(.messageTooLong(count: count, limit: maxMessageGraphemes))
    }

    if let keyPrefix = detectBlockedAPIKeyPrefix(in: trimmedMessage) {
      return .failure(.containsPossibleAPIKey(prefix: keyPrefix))
    }

    let trimmedEmail = replyEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedEmail: String?
    if trimmedEmail.isEmpty {
      normalizedEmail = nil
    } else {
      if let keyPrefix = detectBlockedAPIKeyPrefix(in: trimmedEmail) {
        return .failure(.containsPossibleAPIKey(prefix: keyPrefix))
      }
      guard isValidEmail(trimmedEmail) else {
        return .failure(.invalidEmail)
      }
      normalizedEmail = trimmedEmail
    }

    let trimmedDiagnostics = diagnosticsSummary?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedDiagnostics =
      (trimmedDiagnostics?.isEmpty == false) ? trimmedDiagnostics : nil

    return .success(
      FeedbackSubmissionPayload(
        id: id,
        createdAt: createdAt,
        category: category,
        message: trimmedMessage,
        replyEmail: normalizedEmail,
        diagnosticsSummary: normalizedDiagnostics
      )
    )
  }

  public static func isValidEmail(_ email: String) -> Bool {
    let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 254 else { return false }
    let badChars = CharacterSet.whitespacesAndNewlines
      .union(.controlCharacters)
      .union(CharacterSet(charactersIn: "<>"))
    guard trimmed.rangeOfCharacter(from: badChars) == nil else { return false }

    let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
    guard parts.count == 2 else { return false }
    let local = parts[0]
    let domain = parts[1]
    guard !local.isEmpty, local.count <= 64, !domain.isEmpty, domain.count <= 253 else {
      return false
    }
    guard !local.hasPrefix("."), !local.hasSuffix("."), !local.contains("..") else {
      return false
    }
    guard !domain.hasPrefix("."), !domain.hasSuffix("."), !domain.contains("..") else {
      return false
    }

    let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2 else { return false }
    for label in labels {
      guard !label.isEmpty, !label.hasPrefix("-"), !label.hasSuffix("-") else {
        return false
      }
      guard
        label.allSatisfy({ ch in
          ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-")
        })
      else {
        return false
      }
    }
    guard let tld = labels.last, tld.count >= 2 else { return false }
    return true
  }

  private static func matchesTokenPrefix(_ prefix: String, in text: String) -> Bool {
    var searchStart = text.startIndex
    while searchStart < text.endIndex,
      let range = text.range(
        of: prefix,
        options: [.caseInsensitive],
        range: searchStart..<text.endIndex
      )
    {
      let isTokenStart: Bool
      if range.lowerBound == text.startIndex {
        isTokenStart = true
      } else {
        let prevIndex = text.index(before: range.lowerBound)
        let prevScalar = text[prevIndex].unicodeScalars.first
        isTokenStart = prevScalar.map { !CharacterSet.alphanumerics.contains($0) } ?? true
      }
      if isTokenStart {
        return true
      }
      searchStart = range.upperBound
    }
    return false
  }
}
