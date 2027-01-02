import EnviousWisprCore
import SwiftUI
import UIKit

/// Sheet for adding a custom word alongside optional comma-separated "Heard as" mishearings,
/// or merging new mishearings into an existing word.
struct QuickAddWordSheet: View {
  let initialWord: String
  let initialHeardAs: String
  let existingRecords: [CustomWordRecord]
  let onSaved: ((QuickAddOutcome) -> Void)?

  @Environment(\.dismiss) private var dismiss
  @State private var word: String
  @State private var heardAs: String
  @State private var records: [CustomWordRecord]
  @State private var problem: String?
  @State private var isSaving = false
  @FocusState private var focusedField: Field?

  private enum Field: Hashable {
    case word
    case heardAs
  }

  private struct SaveError: Error, Sendable {
    let message: String
  }

  init(
    initialWord: String = "",
    initialHeardAs: String = "",
    existingRecords: [CustomWordRecord] = [],
    onSaved: ((QuickAddOutcome) -> Void)? = nil
  ) {
    self.initialWord = initialWord
    self.initialHeardAs = initialHeardAs
    self.existingRecords = existingRecords
    self.onSaved = onSaved
    _word = State(initialValue: initialWord)
    _heardAs = State(initialValue: initialHeardAs)
    _records = State(initialValue: existingRecords)
  }

  private var isBlank: Bool {
    word.allSatisfy(\.isWhitespace)
  }

  private var existingDictionaryTerms: Set<String> {
    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
    var terms: Set<String> = []
    for entry in records {
      if entry.word.caseInsensitiveCompare(trimmed) != .orderedSame {
        terms.insert(entry.word)
      }
      terms.formUnion(entry.aliases)
    }
    return terms
  }

  var body: some View {
    ScrollViewReader { page in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Card(spacing: 8) {
            Text("How it should be written")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Color(Palette.secondaryText))
              .accessibilityAddTraits(.isHeader)

            TextField(
              "Name or word",
              text: $word,
              prompt: Text("Name or word").foregroundStyle(Color(Palette.secondaryText))
            )
            .font(.body)
            .focused($focusedField, equals: .word)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { focusedField = .heardAs }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityLabel("How it should be written")
            .accessibilityIdentifier("quick add word field")
          }
          .id(Field.word)

          Card(spacing: 8) {
            Text("Heard as (optional)")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Color(Palette.secondaryText))
              .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
              TextField(
                "Envious whisper",
                text: $heardAs,
                prompt: Text("Envious whisper")
                  .foregroundStyle(Color(Palette.secondaryText)),
                axis: .vertical
              )
              .lineLimit(1...4)
              .font(.body)
              .focused($focusedField, equals: .heardAs)
              .autocorrectionDisabled()
              .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
              .accessibilityLabel("Heard as")
              .accessibilityIdentifier("quick add heard as field")

              WordAliasSuggestionsRow(
                word: word,
                heardAs: $heardAs,
                usesNewlineAliases: false,
                existingDictionaryTerms: existingDictionaryTerms
              )
            }
          }
          .id(Field.heardAs)

          if let problem {
            Text(problem)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .padding(.horizontal, 6)
              .accessibilityIdentifier("quick add error")
          }
        }
        .padding(20)
      }
      .onKeyboardGrowth {
        if let focusedField {
          withAnimation { page.scrollTo(focusedField, anchor: .center) }
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Add word")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save)
          .disabled(isBlank || isSaving)
          .accessibilityIdentifier("quick add save")
      }
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { focusedField = nil }
      }
    }
    .onAppear {
      refreshRecords()
    }
    .onChange(of: word) { problem = nil }
    .onChange(of: heardAs) { problem = nil }
  }

  private func refreshRecords() {
    if let latest = try? CustomDictionaryStore(appGroup: appGroup)?.readRecords() {
      records = latest
    }
  }

  private func save() {
    let targetWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !targetWord.isEmpty, !isSaving else { return }
    let parsedAliases = CustomWordsTransfer.parseEditedAliases(
      heardAs,
      usesNewlineSeparation: false
    )
    isSaving = true
    problem = nil
    focusedField = nil

    Task {
      let result = await Task.detached(priority: .userInitiated) {
        Self.performSave(word: targetWord, heardAs: parsedAliases)
      }.value
      isSaving = false
      switch result {
      case .success(let outcome):
        switch outcome {
        case .added(let record):
          Announcement.keyboardChanged.post()
          UIAccessibility.announce(
            String(localized: "Added \(record.word) to your dictionary.")
          )
        case .mergedAliases(let record):
          Announcement.keyboardChanged.post()
          UIAccessibility.announce(
            String(localized: "Updated \(record.word) in your dictionary.")
          )
        case .alreadyPresent(let record):
          UIAccessibility.announce(
            String(localized: "\(record.word) is already in your dictionary.")
          )
        }
        onSaved?(outcome)
        dismiss()
      case .failure(let error):
        problem = error.message
        UIAccessibility.announce(error.message)
      }
    }
  }

  private nonisolated static func performSave(
    word: String,
    heardAs: [String]
  ) -> Result<QuickAddOutcome, SaveError> {
    guard let store = CustomDictionaryStore(appGroup: appGroup) else {
      return .failure(
        SaveError(message: String(localized: "Your dictionary is not available right now."))
      )
    }
    do {
      return .success(try store.quickAdd(word: word, heardAs: heardAs))
    } catch CustomDictionaryError.emptyWord {
      return .failure(SaveError(message: String(localized: "Enter a word to save.")))
    } catch CustomDictionaryError.busy {
      return .failure(
        SaveError(message: String(localized: "Your dictionary is busy. Try again in a moment."))
      )
    } catch CustomDictionaryError.corruptedFile {
      return .failure(
        SaveError(message: String(localized: "Your dictionary could not be read."))
      )
    } catch {
      return .failure(SaveError(message: String(localized: "That could not be saved. Try again.")))
    }
  }
}
