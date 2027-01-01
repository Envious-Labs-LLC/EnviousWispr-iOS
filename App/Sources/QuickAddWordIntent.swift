import AppIntents
import EnviousWisprCore
import Foundation

/// Adds a custom word and optional heard-as aliases to the shared dictionary without opening the app.
struct AddCustomWordIntent: AppIntent {
  static let title: LocalizedStringResource = "Add custom word"
  static let description = IntentDescription(
    "Adds a word and optional heard-as phrases to your EnviousWispr custom dictionary."
  )
  static let supportedModes: IntentModes = .background

  @Parameter(title: "Word")
  var word: String

  @Parameter(title: "Heard as")
  var heardAs: [String]?

  @Parameter(title: "Keep capitalization", default: false)
  var caseSensitive: Bool

  init() {}

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let targetWord = word
    let targetAliases = heardAs ?? []
    let keepCapitalization = caseSensitive

    let outcome = try await Task.detached(priority: .userInitiated) {
      try Self.performQuickAdd(
        word: targetWord,
        heardAs: targetAliases,
        caseSensitive: keepCapitalization
      )
    }.value

    switch outcome {
    case .added(let record):
      Announcement.keyboardChanged.post()
      return .result(dialog: IntentDialog("Added \(record.word) to your dictionary."))
    case .mergedAliases(let record):
      Announcement.keyboardChanged.post()
      return .result(dialog: IntentDialog("Updated \(record.word) in your dictionary."))
    case .alreadyPresent(let record):
      return .result(dialog: IntentDialog("\(record.word) is already in your dictionary."))
    }
  }

  private static func performQuickAdd(
    word: String,
    heardAs: [String],
    caseSensitive: Bool
  ) throws(QuickAddWordError) -> QuickAddOutcome {
    guard let store = CustomDictionaryStore(appGroup: appGroup) else {
      throw QuickAddWordError.storeUnavailable
    }
    do {
      return try store.quickAdd(word: word, heardAs: heardAs, caseSensitive: caseSensitive)
    } catch let error as CustomDictionaryError {
      switch error {
      case .emptyWord:
        throw QuickAddWordError.emptyWord
      case .busy:
        throw QuickAddWordError.busy
      case .corruptedFile:
        throw QuickAddWordError.corruptedFile
      case .duplicateWord(let existing):
        throw QuickAddWordError.duplicateWord(existing)
      case .wordNotFound:
        throw QuickAddWordError.unexpectedFailure
      }
    } catch {
      throw QuickAddWordError.unexpectedFailure
    }
  }
}

private enum QuickAddWordError: Error, CustomLocalizedStringResourceConvertible, LocalizedError,
  Sendable
{
  case storeUnavailable
  case emptyWord
  case duplicateWord(String)
  case busy
  case corruptedFile
  case unexpectedFailure

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .storeUnavailable:
      "Your EnviousWispr dictionary is not available right now."
    case .emptyWord:
      "Enter a word to add to your dictionary."
    case .duplicateWord(let word):
      "\(word) is already in your dictionary."
    case .busy:
      "Your dictionary is busy right now. Try again in a moment."
    case .corruptedFile:
      "Your custom dictionary file could not be read. Open EnviousWispr to repair it."
    case .unexpectedFailure:
      "Could not save that word. Try again."
    }
  }

  var errorDescription: String? {
    String(localized: localizedStringResource)
  }
}
