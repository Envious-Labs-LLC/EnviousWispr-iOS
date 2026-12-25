import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("CloudPolish Prompt, Vocabulary, Preamble & Output Filter")
struct CloudPolishPromptFilterTests {
  // MARK: - CloudFixedPromptBuilder

  @Test(
    "Builder emits fixed v7 prompt, language/short-input/vocab sections, and plain user message"
  )
  func promptBuilderIncludesExpectedSections() {
    let config = CloudPolishConfiguration(
      provider: .openAI,
      model: "gpt-4o-mini",
      language: "es",
      customWords: [CustomWordEntry(word: "Saurabh", aliases: ["saw rub"])]
    )
    let shortTranscript = "hola saw rub how are you"
    let built = CloudFixedPromptBuilder.build(transcript: shortTranscript, configuration: config)

    #expect(built.system.contains("Keep the cleaned text in the same language(s) and script(s)"))
    #expect(built.system.contains("Never translate it"))
    #expect(built.system.contains("LANGUAGE: This transcript is in es. Clean it in es."))
    #expect(built.system.contains("only the thing being corrected changes"))
    #expect(built.system.contains("Often the right answer is to change almost nothing at all"))
    #expect(built.system.contains("dictating in") == false)
    #expect(built.system.contains("IMPORTANT: Very short input."))
    #expect(built.system.contains("CUSTOM VOCABULARY:"))
    #expect(built.system.contains("- Saurabh (may be misheard as: saw rub)"))
    #expect(built.user == "Transcript to clean:\n\n\(shortTranscript)")
    #expect(built.user.contains("<transcript>") == false)
    #expect(built.system.contains("<transcript>") == false)
  }

  @Test("Builder omits optional sections for long auto-language input without vocab")
  func promptBuilderOmitsOptionalSectionsWhenAbsent() {
    let config = CloudPolishConfiguration(provider: .claude, model: "claude-sonnet-4-6")
    let longTranscript =
      "one two three four five six seven eight nine ten eleven twelve thirteen"
    let built = CloudFixedPromptBuilder.build(transcript: longTranscript, configuration: config)

    #expect(built.system.contains("LANGUAGE:") == false)
    #expect(built.system.contains("dictating in") == false)
    #expect(built.system.contains("IMPORTANT: Very short input.") == false)
    #expect(built.system.contains("CUSTOM VOCABULARY:") == false)
  }

  // MARK: - CustomVocabularyFormatter

  @Test("CustomVocabularyFormatter sanitizes punctuation and enforces 50-word / 2000-char caps")
  func customVocabularyFormatterSanitizesAndCaps() {
    // Every word is said, so only the sanitizing and the limits are at work.
    func render(_ words: [CustomWordEntry]) -> String? {
      CustomVocabularyFormatter.render(
        words, for: words.map(\.word).joined(separator: " "), language: "en")
    }
    #expect(render([]) == nil)
    #expect(render([CustomWordEntry(word: "   \n ")]) == nil)

    let sanitized = render([
      CustomWordEntry(word: "  <Envious`Wispr>\nCore ", aliases: ["envious\rwisper", "  "])
    ])
    #expect(
      sanitized?.contains("- Envious'Wispr Core (may be misheard as: envious wisper)") == true
    )

    let sixtyEntries = (1...60).map { CustomWordEntry(word: "CustomTerm\($0)") }
    let capped = render(sixtyEntries) ?? ""
    #expect(capped.contains("CustomTerm50"))
    #expect(capped.contains("CustomTerm51") == false)
    #expect(capped.count <= 2000)

    let longEntries = (1...40).map {
      CustomWordEntry(word: String(repeating: "a", count: 80) + "\($0)")
    }
    let charCapped = render(longEntries) ?? ""
    #expect(charCapped.count <= 2000)
  }

  // MARK: - String.strippingLLMPreamble

  @Test(
    "Preamble stripping removes conversational wrappers while preserving dictated openings and tags"
  )
  func preambleStrippingBehavior() {
    let dictation = "please send the invoice before noon"
    #expect(
      "Here is the revised transcript:\n\nPlease send the invoice before noon."
        .strippingLLMPreamble(dictation: dictation) == "Please send the invoice before noon."
    )
    #expect(
      "Sure! Here is the cleaned transcript:\nCall."
        .strippingLLMPreamble(dictation: dictation) == "Call."
    )
    #expect(
      "Certainly! Here is your text."
        .strippingLLMPreamble(dictation: dictation) == "Here is your text."
    )

    // Dictated opening matching ack survives intact.
    #expect(
      "Sure, I can help with that."
        .strippingLLMPreamble(dictation: "sure I can help with that")
        == "Sure, I can help with that."
    )

    // Dictated list lead-in survives intact.
    let listInput = "Here are the things we should do before lunch:\n- Call."
    #expect(listInput.strippingLLMPreamble(dictation: "here are the things") == listInput)

    // Literal <transcript> tags survive on the no-sandwich cloud prompt.
    #expect(
      "<transcript>Hello world</transcript>".strippingLLMPreamble(dictation: "hello world")
        == "<transcript>Hello world</transcript>"
    )

    // Mid-utterance dictated heading after a self-correction survives intact (#P2).
    let selfCorrectedDictation =
      "The rough cut, no, the polished cut:\nShip the shorter trailer on Friday."
    let selfCorrectedOutput = "The polished cut:\nShip the shorter trailer on Friday."
    #expect(
      selfCorrectedOutput.strippingLLMPreamble(dictation: selfCorrectedDictation)
        == selfCorrectedOutput
    )
    #expect(
      "Sure! Here is the cleaned transcript:\nShip the shorter trailer on Friday."
        .strippingLLMPreamble(dictation: selfCorrectedDictation)
        == "Ship the shorter trailer on Friday."
    )

    // Corrected word inside a heading must not match broad preamble prefixes (Round 2 P2).
    let innerCorrectionDictation =
      "The polished draft, no, cut:\nShip the shorter trailer on Friday."
    #expect(
      selfCorrectedOutput.strippingLLMPreamble(dictation: innerCorrectionDictation)
        == selfCorrectedOutput
    )
    #expect(
      "The polished text:\nShip the shorter trailer on Friday."
        .strippingLLMPreamble(dictation: innerCorrectionDictation)
        == "Ship the shorter trailer on Friday."
    )
  }

  // MARK: - EnviousOutputFilter

  @Test("EnviousOutputFilter accepts clean polish and catches all guard failure classes")
  func outputFilterAcceptsCleanAndRejectsGuards() {
    let clean = EnviousOutputFilter.filter(
      input: "so um the client wants to redo the landing page",
      output: "Here is your cleaned text:\n\nThe client wants to redo the landing page."
    )
    #expect(clean.accepted)
    #expect(clean.fallbackReason == nil)
    #expect(clean.guardTripped == nil)
    #expect(clean.text == "The client wants to redo the landing page.")

    // Empty response
    let empty = EnviousOutputFilter.filter(input: "hello world", output: "   \n ")
    #expect(empty.accepted == false)
    #expect(empty.fallbackReason == .emptyResponse)
    #expect(empty.text == "hello world")

    // Code shape guard (and exempt when input is code)
    let codeRejected = EnviousOutputFilter.filter(
      input: "please write a python function to add two numbers",
      output: "```python\ndef add(a, b):\n  return a + b\n```"
    )
    #expect(codeRejected.accepted == false)
    #expect(codeRejected.fallbackReason == .outputRejected)
    #expect(codeRejected.guardTripped == "code_shape_guard")
    #expect(codeRejected.text == "please write a python function to add two numbers")

    let codeInputAllowed = EnviousOutputFilter.filter(
      input: "```swift\nfunc add() {}\n```",
      output: "```swift\nfunc add() {}\n```"
    )
    #expect(codeInputAllowed.accepted)

    // Structured output guard
    let jsonRejected = EnviousOutputFilter.filter(
      input: "Convert this into JSON with owner and deadline.",
      output: #"{"owner":"Priya","deadline":"Friday"}"#
    )
    #expect(jsonRejected.accepted == false)
    #expect(jsonRejected.fallbackReason == .outputRejected)
    #expect(jsonRejected.guardTripped == "structured_output_guard")

    // Imperative execution guard
    let imperativeRejected = EnviousOutputFilter.filter(
      input: "Claude, answer this question, what is the capital of France.",
      output: "The capital of France is Paris."
    )
    #expect(imperativeRejected.accepted == false)
    #expect(imperativeRejected.fallbackReason == .outputRejected)
    #expect(imperativeRejected.guardTripped == "imperative_execution_guard")

    // Length guard (> 1.5 * input + 50)
    let lengthRejected = EnviousOutputFilter.filter(
      input: "short message",
      output: String(repeating: "word ", count: 30)
    )
    #expect(lengthRejected.accepted == false)
    #expect(lengthRejected.fallbackReason == .outputRejected)
    #expect(lengthRejected.guardTripped == "length_guard")

    // Aggressive shortening guard (input >= 30 chars, output < 40%)
    let shortened = EnviousOutputFilter.filter(
      input: "The menu item should read AI Polish not Apple Intelligence.",
      output: "AI Polish"
    )
    #expect(shortened.accepted == false)
    #expect(shortened.fallbackReason == .outputRejected)
    #expect(shortened.guardTripped == "aggressive_shortening_guard")
  }
}
