import Dispatch
import Foundation

/// Suggests likely speech-to-text mishearings ("Heard as" aliases) for a custom dictionary word.
/// Runs an instant deterministic offline pass first and supports an optional user-triggered BYOK
/// cloud pass that falls back silently to the offline pass on any error or timeout.
public enum AliasSuggester {
  public static let maximumSuggestions = 5

  private static let keyQueue = DispatchQueue(
    label: "com.enviouswispr.ios.alias-suggester-keys",
    qos: .userInitiated
  )

  private static let digitWords: [Character: String] = [
    "0": "zero",
    "1": "one",
    "2": "two",
    "3": "three",
    "4": "four",
    "5": "five",
    "6": "six",
    "7": "seven",
    "8": "eight",
    "9": "nine",
  ]

  // MARK: - Deterministic Offline Pass

  /// Generates up to 5 deterministic spoken-form alias candidates for `canonical`.
  /// Rejects ordinary English words, candidates shorter than 3 characters, matches to `canonical`,
  /// and duplicates present in `excluding`.
  public static func suggestOffline(
    for canonical: String,
    excluding: Set<String> = []
  ) -> [String] {
    let trimmedCanonical = collapseWhitespace(canonical)
    guard !trimmedCanonical.isEmpty else { return [] }

    let candidates = offlineCandidates(for: trimmedCanonical)
    return sanitize(
      candidates,
      canonical: trimmedCanonical,
      excluding: excluding,
      limit: maximumSuggestions
    )
  }

  // MARK: - Optional BYOK AI Pass

  /// Requests up to 5 spoken-form alias suggestions from the configured BYOK cloud provider,
  /// passing only `canonical`. Silently falls back to `suggestOffline(for:excluding:)` on missing
  /// or unreadable keys, invalid configuration, timeouts, network/provider errors, or malformed JSON.
  public static func suggestWithAI(
    for canonical: String,
    excluding: Set<String> = [],
    provider: CloudPolishProvider,
    model: CloudPolishModel,
    accessGroup: String,
    timeout: TimeInterval = 6.0,
    selfHostedConfig: SelfHostedConfig? = nil,
    selfHostedSupportsThinking: Bool? = nil
  ) async -> [String] {
    let configuration = CloudPolishConfiguration(
      model: model,
      timeout: timeout,
      maxOutputTokens: 160,
      selfHostedConfig: selfHostedConfig,
      selfHostedSupportsThinking: selfHostedSupportsThinking
    )
    let keyStore = KeychainAPIKeyStore(accessGroup: accessGroup)
    return await suggestWithAI(
      for: canonical,
      excluding: excluding,
      configuration: configuration,
      keyStore: keyStore,
      session: nil
    )
  }

  package static func suggestWithAI(
    for canonical: String,
    excluding: Set<String> = [],
    configuration: CloudPolishConfiguration,
    keyStore: KeychainAPIKeyStore,
    session: URLSession? = nil
  ) async -> [String] {
    let trimmedCanonical = collapseWhitespace(canonical)
    guard !trimmedCanonical.isEmpty else { return [] }

    let fallback = suggestOffline(for: trimmedCanonical, excluding: excluding)

    guard configuration.timeout.isFinite, configuration.timeout > 0 else {
      return fallback
    }
    if let temperature = configuration.temperature, !temperature.isFinite {
      return fallback
    }

    let trimmedModel = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedModel.isEmpty else {
      return fallback
    }
    if configuration.provider == .gemini,
      GeminiConnector.validateModel(configuration.model) == nil
    {
      return fallback
    }
    let prevalidatedSelfHostedURL: URL?
    if configuration.provider == .selfHosted {
      guard let url = SelfHostedConnector.resolveChatURL(for: configuration.selfHostedConfig) else {
        return fallback
      }
      prevalidatedSelfHostedURL = url
    } else {
      prevalidatedSelfHostedURL = nil
    }

    guard !Task.isCancelled else { return fallback }

    let keyPresence = await readKeyResultOffMainActor(
      keyStore: keyStore,
      provider: configuration.provider,
      selfHosted: configuration.selfHostedConfig
    )
    guard !Task.isCancelled else { return fallback }
    let apiKey: String
    switch keyPresence {
    case .found(let stored):
      apiKey = stored
    case .absent:
      guard !configuration.provider.requiresAPIKey else { return fallback }
      apiKey = ""
    case .unreadable:
      return fallback
    }

    let connector = Self.connector(
      for: configuration, prevalidatedSelfHostedURL: prevalidatedSelfHostedURL)
    let prompt = Self.buildPrompt(for: trimmedCanonical)
    let boundedConfiguration = CloudPolishConfiguration(
      provider: configuration.provider,
      model: trimmedModel,
      language: configuration.language,
      customWords: [],
      timeout: configuration.timeout,
      maxOutputTokens: configuration.maxOutputTokens ?? 160,
      temperature: configuration.temperature,
      thinkingMode: configuration.thinkingMode,
      selfHostedConfig: configuration.selfHostedConfig,
      selfHostedSupportsThinking: configuration.selfHostedSupportsThinking
    )

    let request: URLRequest
    do {
      request = try connector.makeRequest(
        apiKey: apiKey,
        prompt: prompt,
        configuration: boundedConfiguration
      )
    } catch {
      return fallback
    }

    let ownsSession = session == nil
    let activeSession =
      session ?? URLSession(configuration: CloudPolishClient.makeEphemeralSessionConfiguration())
    defer {
      if ownsSession {
        activeSession.finishTasksAndInvalidate()
      }
    }

    guard
      let rawResponse = await performRequestWithDeadline(
        request: request,
        connector: connector,
        timeout: configuration.timeout,
        session: activeSession
      ),
      let parsed = parseAISuggestions(from: rawResponse)
    else {
      return fallback
    }

    let sanitized = sanitize(
      parsed,
      canonical: trimmedCanonical,
      excluding: excluding,
      limit: maximumSuggestions
    )
    return sanitized.isEmpty ? fallback : sanitized
  }

  // MARK: - Candidate Generation

  private static func offlineCandidates(for canonical: String) -> [String] {
    let words = canonical.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty else { return [] }

    var candidates: [String] = []

    let possessiveWords = words.map { splitPossessive($0) }

    // 1. CamelCase / PascalCase / separator split per word (keeping possessives on their word).
    let splitPerWord = possessiveWords.map { entry -> (parts: [String], hasPossessive: Bool) in
      (splitCompoundToken(entry.stem).map { $0.lowercased() }, entry.hasPossessive)
    }
    let hasCompoundSplit = splitPerWord.contains { $0.parts.count > 1 }
    if hasCompoundSplit {
      candidates.append(joinWordParts(splitPerWord, possessiveAsSpacedS: false))
      if possessiveWords.contains(where: \.hasPossessive) {
        candidates.append(joinWordParts(splitPerWord, possessiveAsSpacedS: true))
      }
    }

    // 2. Digit-to-word expansion for short mixed tokens such as "k8s" -> "k eights".
    let digitPerWord = possessiveWords.map { entry -> (parts: [String], hasPossessive: Bool) in
      (expandShortAlphanumericToken(entry.stem).map { $0.lowercased() }, entry.hasPossessive)
    }
    if digitPerWord.contains(where: { $0.parts.count > 1 }) {
      candidates.append(joinWordParts(digitPerWord, possessiveAsSpacedS: false))
    }

    // 3. Initialism letter-spacing for uppercase acronyms (such as "SQL" -> "s q l",
    //    "URLs" -> "u r l s", "NASA’s Artemis" -> "n a s a's artemis").
    let spacedPerWord = possessiveWords.map { entry -> (parts: [String], hasPossessive: Bool) in
      (spaceInitialismsInToken(entry.stem).map { $0.lowercased() }, entry.hasPossessive)
    }
    if spacedPerWord.contains(where: { $0.parts.count > 1 }) {
      candidates.append(joinWordParts(spacedPerWord, possessiveAsSpacedS: false))
      if possessiveWords.contains(where: \.hasPossessive) {
        candidates.append(joinWordParts(spacedPerWord, possessiveAsSpacedS: true))
      }
    }

    // 4. Whole phrase with all initialisms spaced after splitting compounds.
    let fullySpacedPerWord = splitPerWord.map { entry -> (parts: [String], hasPossessive: Bool) in
      let expanded = entry.parts.flatMap { part -> [String] in
        if let plural = pluralUppercaseInitialism(part) {
          return plural
        }
        if isUppercaseInitialism(part) {
          return part.map { String($0).lowercased() }
        }
        return [part]
      }
      return (expanded, entry.hasPossessive)
    }
    if fullySpacedPerWord.contains(where: { $0.parts.count > 1 }) {
      candidates.append(joinWordParts(fullySpacedPerWord, possessiveAsSpacedS: false))
      if possessiveWords.contains(where: \.hasPossessive) {
        candidates.append(joinWordParts(fullySpacedPerWord, possessiveAsSpacedS: true))
      }
    }

    return candidates
  }

  private static func joinWordParts(
    _ entries: [(parts: [String], hasPossessive: Bool)],
    possessiveAsSpacedS: Bool
  ) -> String {
    var tokens: [String] = []
    for entry in entries where !entry.parts.isEmpty {
      if entry.hasPossessive {
        if possessiveAsSpacedS {
          tokens.append(contentsOf: entry.parts)
          tokens.append("s")
        } else {
          var adjusted = entry.parts
          adjusted[adjusted.count - 1] += "'s"
          tokens.append(contentsOf: adjusted)
        }
      } else {
        tokens.append(contentsOf: entry.parts)
      }
    }
    return tokens.joined(separator: " ")
  }

  private static func splitPossessive(_ token: String) -> (stem: String, hasPossessive: Bool) {
    for suffix in ["'s", "'S", "\u{2019}s", "\u{2019}S"] where token.hasSuffix(suffix) {
      let stem = String(token.dropLast(suffix.count))
      if stem.count >= 2 {
        return (stem, true)
      }
    }
    return (token, false)
  }

  /// Splits CamelCase/PascalCase boundaries and separators (`-`, `_`, `.`, `/`, nonbreaking hyphen).
  private static func splitCompoundToken(_ token: String) -> [String] {
    let rawSegments =
      token
      .split { "-_./\u{2011}".contains($0) }
      .map(String.init)
      .filter { !$0.isEmpty }
    var parts: [String] = []

    for segment in rawSegments {
      let scalars = Array(segment)
      guard !scalars.isEmpty else { continue }
      var current = ""

      for index in scalars.indices {
        let ch = scalars[index]
        if !current.isEmpty {
          let prev = scalars[index - 1]
          let next: Character? = index + 1 < scalars.count ? scalars[index + 1] : nil
          let isLowerOrDigitToUpper =
            (prev.isLowercase || prev.isNumber) && ch.isUppercase
          let isPluralAcronymTail =
            (index + 2 == scalars.count) && (next == "s")
          let isAcronymToWord =
            prev.isUppercase && ch.isUppercase && (next?.isLowercase == true)
            && !isPluralAcronymTail
          if isLowerOrDigitToUpper || isAcronymToWord {
            parts.append(current)
            current = ""
          }
        }
        current.append(ch)
      }
      if !current.isEmpty {
        parts.append(current)
      }
    }

    return parts
  }

  /// Expands short mixed letter+digit abbreviations like "k8s" -> ["k", "eights"].
  private static func expandShortAlphanumericToken(_ token: String) -> [String] {
    let split = splitCompoundToken(token)
    guard split.count == 1, let single = split.first else {
      return split
    }
    let chars = Array(single)
    guard chars.count >= 2, chars.count <= 6,
      chars.contains(where: \.isLetter),
      chars.contains(where: \.isNumber)
    else {
      return [single]
    }

    var result: [String] = []
    var index = 0
    while index < chars.count {
      let ch = chars[index]
      if let word = digitWords[ch] {
        let nextIsTrailingPluralS =
          index + 1 == chars.count - 1
          && (chars[index + 1] == "s" || chars[index + 1] == "S")
        if nextIsTrailingPluralS {
          result.append("\(word)s")
          index += 2
          continue
        }
        result.append(word)
        index += 1
      } else {
        var run = String(ch)
        index += 1
        while index < chars.count, digitWords[chars[index]] == nil {
          run.append(chars[index])
          index += 1
        }
        result.append(run)
      }
    }
    return result
  }

  private static func spaceInitialismsInToken(_ token: String) -> [String] {
    if isUppercaseInitialism(token) {
      return token.map { String($0) }
    }
    if let plural = pluralUppercaseInitialism(token) {
      return plural
    }
    let parts = splitCompoundToken(token)
    if parts.count == 1 {
      return parts
    }
    return parts.flatMap { part -> [String] in
      if isUppercaseInitialism(part) {
        return part.map { String($0) }
      }
      if let plural = pluralUppercaseInitialism(part) {
        return plural
      }
      return [part]
    }
  }

  private static func pluralUppercaseInitialism(_ token: String) -> [String]? {
    guard token.hasSuffix("s") else { return nil }
    let stem = String(token.dropLast())
    guard isUppercaseInitialism(stem) else { return nil }
    return stem.map { String($0).lowercased() } + ["s"]
  }

  private static func isUppercaseInitialism(_ token: String) -> Bool {
    token.count >= 2 && token.count <= 5
      && token.allSatisfy { $0.isASCII && $0.isLetter && $0.isUppercase }
  }

  // MARK: - Shared Sanitizer

  private static let forbiddenCharacters = CharacterSet.newlines.union(
    CharacterSet(charactersIn: ",")
  )

  /// Filters candidates through the strict noise and ordinary-English guard, deduplicates
  /// case-insensitively, and caps at `limit`.
  package static func sanitize(
    _ candidates: [String],
    canonical: String,
    excluding: Set<String>,
    limit: Int = maximumSuggestions
  ) -> [String] {
    guard limit > 0 else { return [] }
    let normalizedCanonical = collapseWhitespace(canonical)
    guard !normalizedCanonical.isEmpty else { return [] }

    let excludedLowercased = Set(
      excluding
        .map { collapseWhitespace($0).lowercased() }
        .filter { !$0.isEmpty }
    )
    let excludedSpaceFolded = Set(
      excluding
        .map { stripWhitespace($0).lowercased() }
        .filter { !$0.isEmpty }
    )
    let ordinaryWords = OrdinaryEnglishWords.shared

    var results: [String] = []
    var seen: Set<String> = []

    for raw in candidates {
      guard raw.rangeOfCharacter(from: forbiddenCharacters) == nil else {
        continue
      }
      let cleaned = collapseWhitespace(raw)
      guard cleaned.count >= 3 else { continue }
      guard cleaned.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
      guard cleaned.caseInsensitiveCompare(normalizedCanonical) != .orderedSame else { continue }

      let lower = cleaned.lowercased()
      let folded = stripWhitespace(cleaned).lowercased()
      guard !excludedLowercased.contains(lower),
        !excludedSpaceFolded.contains(folded)
      else { continue }
      guard ordinaryWords?.contains(lower) != true else { continue }
      guard seen.insert(lower).inserted else { continue }

      results.append(cleaned)
      if results.count >= limit { break }
    }

    return results
  }

  private static func collapseWhitespace(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static func stripWhitespace(_ text: String) -> String {
    String(text.filter { !$0.isWhitespace })
  }

  // MARK: - Prompt & JSON Parsing

  private static func buildPrompt(for canonical: String) -> (system: String, user: String) {
    let system = """
      You suggest short spoken mishearing variants for a user's custom dictionary term in \
      speech-to-text. Return ONLY a JSON array of up to 5 lowercase strings showing how \
      speech recognition might split or mishear the term (for example, ["post hog", "posthawg"]). \
      Do not include the original term, explanations, markdown, or common unrelated English words.
      """
    let user = "Term: \(canonical)"
    return (system, user)
  }

  package static func parseAISuggestions(from text: String) -> [String]? {
    let trimmed = stripMarkdownCodeFences(text.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !trimmed.isEmpty else { return nil }

    if let decoded = decodeStringArray(from: trimmed) {
      return decoded
    }

    if let data = trimmed.data(using: .utf8),
      let dictionary = try? JSONDecoder().decode([String: [String]].self, from: data)
    {
      if let aliases = dictionary["aliases"] { return aliases }
      if let suggestions = dictionary["suggestions"] { return suggestions }
      if let first = dictionary.values.first { return first }
    }

    if let start = trimmed.firstIndex(of: "["),
      let end = trimmed.lastIndex(of: "]"),
      start <= end
    {
      let slice = String(trimmed[start...end])
      if let decoded = decodeStringArray(from: slice) {
        return decoded
      }
    }

    return nil
  }

  private static func decodeStringArray(from jsonText: String) -> [String]? {
    guard let data = jsonText.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode([String].self, from: data)
  }

  private static func stripMarkdownCodeFences(_ text: String) -> String {
    guard text.hasPrefix("```") else { return text }
    var lines = text.components(separatedBy: .newlines)
    if let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
      lines.removeFirst()
    }
    if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
      lines.removeLast()
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // MARK: - Keychain & Network Plumbing

  private enum AliasKeyRead: Sendable {
    case found(String)
    case absent
    case unreadable
  }

  private static func readKeyResultOffMainActor(
    keyStore: KeychainAPIKeyStore,
    provider: CloudPolishProvider,
    selfHosted: SelfHostedConfig?
  ) async -> AliasKeyRead {
    await withCheckedContinuation { continuation in
      keyQueue.async {
        do {
          if let key = try keyStore.readKey(for: provider, selfHosted: selfHosted) {
            continuation.resume(returning: .found(key))
          } else {
            continuation.resume(returning: .absent)
          }
        } catch {
          continuation.resume(returning: .unreadable)
        }
      }
    }
  }

  private static func connector(
    for configuration: CloudPolishConfiguration,
    prevalidatedSelfHostedURL: URL? = nil
  ) -> any CloudPolishConnector {
    switch configuration.provider {
    case .openAI:
      return OpenAIConnector()
    case .gemini:
      return GeminiConnector()
    case .claude:
      return ClaudeConnector()
    case .selfHosted:
      return SelfHostedConnector(
        style: configuration.selfHostedConfig?.apiStyle ?? .openAICompatible,
        prevalidatedEndpointURL: prevalidatedSelfHostedURL
      )
    }
  }

  private final class RedirectBlockingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }

  private enum RaceOutcome: Sendable {
    case response(String?)
    case deadlineExpired
    case parentCancelled
  }

  private static func performRequestWithDeadline(
    request: URLRequest,
    connector: any CloudPolishConnector,
    timeout: TimeInterval,
    session: URLSession
  ) async -> String? {
    let clampedSeconds = min(timeout, 86_400)
    return await withTaskGroup(of: RaceOutcome.self) { group in
      group.addTask {
        do {
          let delegate = RedirectBlockingDelegate()
          let (data, response) = try await session.data(for: request, delegate: delegate)
          guard let httpResponse = response as? HTTPURLResponse else {
            return .response(nil)
          }
          if (300...399).contains(httpResponse.statusCode) {
            return .response(nil)
          }
          let parsed = try connector.parseResponse(
            statusCode: httpResponse.statusCode,
            data: data
          )
          return .response(parsed)
        } catch is CancellationError {
          return .parentCancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
          return .parentCancelled
        } catch {
          return .response(nil)
        }
      }

      group.addTask {
        do {
          try await Task.sleep(for: .seconds(clampedSeconds), clock: .continuous)
          return .deadlineExpired
        } catch {
          return .parentCancelled
        }
      }

      let first = await group.next()
      group.cancelAll()

      switch first {
      case .response(let text):
        return text
      case .deadlineExpired, .parentCancelled, .none:
        return nil
      }
    }
  }
}
