import Foundation

public struct ContactNameRecord: Equatable, Hashable, Sendable {
  public let givenName: String
  public let familyName: String
  public let nickname: String

  public init(givenName: String = "", familyName: String = "", nickname: String = "") {
    self.givenName = givenName
    self.familyName = familyName
    self.nickname = nickname
  }
}

public enum ContactNameExtractor {
  private static let honorifics: Set<String> = [
    "jr", "sr", "ii", "iii", "iv", "phd", "md", "dr", "mr", "mrs", "ms",
  ]

  private static let joinerScalars: Set<Unicode.Scalar> = [
    "-",
    "'",
    "\u{2019}",  // right single quote
    "\u{2010}",  // Unicode hyphen
  ]

  private static let trimBoundaryCharacters = CharacterSet(
    charactersIn: ".,;:!?\"'()[]{}<>\u{2018}\u{2019}\u{201C}\u{201D}\u{2010}-/\\"
  ).union(.whitespacesAndNewlines).union(.controlCharacters)

  public static func extractWords(
    from contacts: [ContactNameRecord],
    existing: [CustomWordRecord] = []
  ) -> CustomWordsTransfer.ImportPreview {
    let existingKeys = Set(existing.map { dedupKey($0.word) })
    var batchKeys = Set<String>()
    var toAdd: [CustomWordsTransferEntry] = []
    var duplicatesWithExisting = 0
    var skippedEmptyOrInvalid = 0

    for contact in contacts {
      for field in [contact.givenName, contact.familyName, contact.nickname] {
        for rawToken in field.split(whereSeparator: \.isWhitespace) {
          let trimmed = String(rawToken).trimmingCharacters(in: trimBoundaryCharacters)
          guard isDistinctiveNameToken(trimmed) else {
            skippedEmptyOrInvalid += 1
            continue
          }

          let key = dedupKey(trimmed)
          guard batchKeys.insert(key).inserted else {
            continue
          }

          if existingKeys.contains(key) {
            duplicatesWithExisting += 1
            continue
          }

          toAdd.append(CustomWordsTransferEntry(word: trimmed))
        }
      }
    }

    return CustomWordsTransfer.ImportPreview(
      toAdd: toAdd,
      duplicatesWithExisting: duplicatesWithExisting,
      skippedEmptyOrInvalid: skippedEmptyOrInvalid
    )
  }

  private static func isDistinctiveNameToken(_ token: String) -> Bool {
    let scalars = Array(token.unicodeScalars)
    let baseCount = scalars.reduce(0) { count, scalar in
      count + (CharacterSet.nonBaseCharacters.contains(scalar) ? 0 : 1)
    }
    let isSingleHanOrHangul =
      baseCount == 1
      && token.range(of: #"^[\p{Han}\p{Hangul}]$"#, options: .regularExpression) != nil
    guard baseCount >= 2 || isSingleHanOrHangul else { return false }

    var hasLetter = false
    var previousWasJoiner = false

    for (index, scalar) in scalars.enumerated() {
      if CharacterSet.decimalDigits.contains(scalar) {
        return false
      }
      if CharacterSet.letters.contains(scalar) {
        hasLetter = true
        previousWasJoiner = false
      } else if CharacterSet.nonBaseCharacters.contains(scalar) {
        if !hasLetter { return false }
        previousWasJoiner = false
      } else if joinerScalars.contains(scalar) {
        let isEdge = index == 0 || index == scalars.count - 1
        if isEdge || previousWasJoiner { return false }
        previousWasJoiner = true
      } else {
        return false
      }
    }

    guard hasLetter else { return false }

    let lower = token.lowercased()
    if honorifics.contains(lower) {
      return false
    }

    if OrdinaryEnglishWords.shared?.contains(lower) == true {
      return false
    }

    return true
  }

  private static func dedupKey(_ token: String) -> String {
    token.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: "\u{2010}", with: "-")
  }
}
