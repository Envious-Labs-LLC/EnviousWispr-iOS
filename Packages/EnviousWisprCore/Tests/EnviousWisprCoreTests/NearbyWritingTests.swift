import Foundation
import Testing

@testable import EnviousWisprCore

struct NearbyWritingTests {
  private let english = Locale(identifier: "en_US")

  private func typed(
    _ words: String, before: String = "", after: String = "", takesLetters: Bool = true,
    locale: Locale? = nil
  ) -> String {
    NearbyWriting.text(
      words,
      in: .init(before: before, after: after, takesLetters: takesLetters),
      locale: locale ?? english)
  }

  @Test func aNameInTheBoxIsSpelledTheSameWay() {
    let box = "Thanks Priyanka, the PostHog numbers from Siobhan are in."
    #expect(typed("ask priyanka about it", before: box) == "ask Priyanka about it")
    #expect(typed("I sent it to Prianka today", before: box) == "I sent it to Priyanka today")
    #expect(typed("open the post hog page", before: box) == "open the PostHog page")
    #expect(typed("call priyanka", after: box) == "call Priyanka")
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
