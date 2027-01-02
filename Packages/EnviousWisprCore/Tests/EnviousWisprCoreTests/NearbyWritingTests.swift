import Foundation
import Testing

@testable import EnviousWisprCore

struct NearbyWritingTests {
  private let english = Locale(identifier: "en_US")

  private func typed(
    _ words: String, before: String = "", after: String = "", takesLetters: Bool = true,
    locale: Locale? = nil, savedWords: [String] = []
  ) -> String {
    NearbyWriting.text(
      words,
      in: .init(before: before, after: after, takesLetters: takesLetters),
      locale: locale ?? english,
      savedWords: savedWords)
  }

  @Test func aNameInTheBoxIsSpelledTheSameWay() {
    let box = "Thanks Priyanka, the PostHog numbers from Siobhan are in."
    #expect(typed("ask priyanka about it", before: box) == "ask Priyanka about it")
    #expect(typed("I sent it to Prianka today", before: box) == "I sent it to Priyanka today")
    #expect(typed("open the post hog page", before: box) == "open the PostHog page")
    #expect(typed("call priyanka", after: box) == "call Priyanka")
    #expect(typed("send it to shivon", before: box) == "send it to Siobhan")
  }

  @Test func multiWordAndPhoneticNamesRespectTakesLettersAndSavedPrecedence() {
    let box = "Loop in Ananya Rao, Will Chen, Jean-Luc Picard, and Caoimhe."
    #expect(typed("ask ananya row", before: box) == "ask Ananya Rao")
    #expect(typed("ask Will shin", before: box) == "ask Will Chen")
    #expect(typed("ask will chen", before: box) == "ask Will Chen")
    #expect(typed("ask jean luc picard", before: box) == "ask Jean-Luc Picard")
    #expect(typed("ask keeva", before: box) == "ask Caoimhe")

    // Search, address, or number fields (takesLetters == false) leave names untouched.
    #expect(typed("ask priyanka", before: "Priyanka", takesLetters: false) == "ask priyanka")
    #expect(typed("ask ananya row", before: box, takesLetters: false) == "ask ananya row")
    #expect(typed("ask Will shin", before: box, takesLetters: false) == "ask Will shin")

    // Counterexamples from Codex R1 and Challenger: exact spans, digits, diacritics,
    // separators, interior marks, contractions, and all-ordinary lowercase phrases.
    #expect(
      typed("Ask Ananya Rao", before: "Ananya Rao and Ananya Row") == "Ask Ananya Rao")
    #expect(typed("Keep IPv4 enabled", before: "IPv6 is available") == "Keep IPv4 enabled")
    #expect(typed("ask Renée Chen", before: "Renee Chen") == "ask Renée Chen")
    #expect(typed("ask José García", before: "Jose Garcia") == "ask José García")
    #expect(typed("We use Node.js", before: "NodeJS is fast") == "We use Node.js")
    #expect(typed("ananya / row", before: box) == "Ananya / row")
    #expect(typed("Will - shin", before: box) == "Will - shin")
    #expect(typed("i will chin up", before: box) == "i will chin up")
    #expect(
      typed("I can't, don't, we'll", before: "Kant, Donte, Welle") == "I can't, don't, we'll")
    #expect(typed("I shan’t be late", before: "Shant is coming") == "I shan’t be late")
    #expect(typed("Ask Jean-Luc", before: "Jean-Luc or Jean Luc") == "Ask Jean-Luc")

    // macos-5772-saved-name-screen-write precedence.
    #expect(typed("ask keeva", before: box, savedWords: ["caoimhe"]) == "ask Caoimhe")
    #expect(typed("ask ananya row", before: box, savedWords: ["Ananya"]) == "ask Ananya Rao")
    #expect(typed("ask ananya ray", before: box, savedWords: ["Ananya Ray"]) == "ask ananya ray")
    #expect(
      typed("ask Ananya Ray and ananya row", before: box, savedWords: ["Ananya Ray"])
        == "ask Ananya Ray and Ananya Rao")
    #expect(
      typed("open Session Store", before: "See SessionStore", savedWords: ["Session Store"])
        == "open Session Store")
    #expect(typed("ask o'brian", before: "O'Bryan", savedWords: ["O'Brien"]) == "ask o'brian")
    #expect(typed("ask Jean Luc", before: "Jean-Luc", savedWords: ["Jean Luc"]) == "ask Jean Luc")
  }

  @Test func ordinaryWordsDaysAndOtherNamesStay() {
    let box = "Christine will bring the Report on Tuesday. Mark it. Will May come?"
    for words in [
      "Christina said the report is late", "see you on Thursday", "we will mark the date",
      "she may come in June", "that is a good thing to bring",
    ] {
      #expect(typed(words, before: box) == words)
    }
  }

  @Test func namesAreReadInEnglishOnly() {
    #expect(
      typed("priyanka kommt", before: "Priyanka", locale: Locale(identifier: "de_DE"))
        == "priyanka kommt")
  }

  @Test func aGreetingAndASignOffGetTheirOwnLines() {
    #expect(
      typed("Hi Sam, the invoice is ready. Thanks, Alex.")
        == "Hi Sam,\n\nThe invoice is ready.\n\nThanks,\nAlex")
  }

  @Test func otherwiseTheWordsStayOnOneLine() {
    let letter = "Hi Sam, the invoice is ready. Thanks, Alex."
    // Only a greeting, a search box, the middle of a line, or text after the cursor.
    #expect(typed("Hi Sam, are you free today?") == "Hi Sam, are you free today?")
    #expect(typed(letter, takesLetters: false) == letter)
    #expect(typed(letter, before: "So ") == letter)
    #expect(typed(letter, after: " and more") == letter)
    #expect(typed("The invoice is ready. Thanks, Alex.") == "The invoice is ready. Thanks, Alex.")
  }

  @Test func anExclamationStaysWhereItWasSaid() {
    #expect(
      typed("Hi Sam, the invoice is ready. Thanks, Alex!")
        == "Hi Sam,\n\nThe invoice is ready.\n\nThanks,\nAlex!")
  }

  @Test func aLetterInAnotherLanguageThanTheKeyboardsIsLaidOut() {
    #expect(
      typed("Bonjour Camille, le dossier est prêt. Cordialement, Alex.")
        .contains("\n\nCordialement,\nAlex"))
  }
}
