import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("Dictionary words sent to AI polish")
struct RelevantWordsTests {
  /// The names at the end of the dictionary that a test says, after `count` that it never does.
  private func dictionary(of count: Int, ending: [String]) -> [CustomWordEntry] {
    (1...count).map { CustomWordEntry(word: "Quorvax\($0)") }
      + ending.map { CustomWordEntry(word: $0) }
  }

  private func picked(
    _ transcript: String, from words: [String], language: String? = "en"
  ) -> [String] {
    RelevantWords.pick(
      from: words.map { CustomWordEntry(word: $0) }, heardIn: transcript, language: language
    ).map(\.word)
  }

  @Test("A misheard name from the end of 200 words is sent and corrected, and no other word is")
  func misheardNameFromTheEndIsCorrected() async throws {
    let apiKey = "relevant-words-\(UUID().uuidString)"
    let backend = InMemoryKeychainBackend()
    backend.seed(key: apiKey, for: .openAI)
    let client = CloudPolishClient(
      keyStore: KeychainAPIKeyStore(
        service: "com.enviouswispr.ios.api-keys.test",
        accessGroup: "TEAMID.com.enviouswispr.ios.shared",
        backend: backend),
      session: StubURLProtocol.makeIsolatedSession())
    StubURLProtocol.registerRoute(apiKey: apiKey) { _ in
      .http(
        statusCode: 200,
        data: Data(
          #"{"choices":[{"finish_reason":"stop","message":{"content":"Please tell Zsofia the meeting moved."}}]}"#
            .utf8))
    }
    defer { StubURLProtocol.unregisterRoute(apiKey: apiKey) }

    let result = await client.polish(
      "please tell sofia the meeting moved",
      configuration: CloudPolishConfiguration(
        provider: .openAI, model: "gpt-4o-mini", language: "en",
        customWords: dictionary(of: 199, ending: ["Zsofia"])))

    let request = try #require(StubURLProtocol.recordedRequests(for: apiKey).first?.bodyData)
    let body = String(decoding: request, as: UTF8.self)
    #expect(body.contains("- Zsofia"))
    #expect(!body.contains("Quorvax"))
    #expect(result.didPolish)
    #expect(result.text == "Please tell Zsofia the meeting moved.")
  }

  @Test("A word is picked for how it looks, how it sounds, or what it is heard as")
  func picksByLookSoundAndAlias() {
    let names = ["Kubernetes", "PostHog", "Sean", "Siobhan", "Priya Raman", "Björn", "Qwen"]
    #expect(picked("deploy it on cube netes", from: names) == ["Kubernetes"])
    #expect(picked("check post hog today", from: names) == ["PostHog"])
    #expect(picked("can shawn review it", from: names) == ["Sean"])
    #expect(picked("shivon is joining later", from: names) == ["Siobhan"])
    #expect(picked("meet priya tomorrow", from: names) == ["Priya Raman"])
    #expect(picked("it is bjorn's turn", from: names) == ["Björn"])
    #expect(picked("we run it on kwen", from: names) == ["Qwen"])
    let heardAs = [CustomWordEntry(word: "Saurabh", aliases: ["saw rub"])]
    #expect(
      RelevantWords.pick(from: heardAs, heardIn: "send it to saw rub", language: "en") == heardAs)
  }

  @Test("An ordinary word has to be much closer than a name that was never heard before")
  func ordinaryWordsNeedToBeCloser() {
    #expect(picked("please send me the report", from: ["Resend"]).isEmpty)
    #expect(picked("we use resend for that", from: ["Resend"]) == ["Resend"])
    #expect(picked("i will see you soon", from: ["Sean"]).isEmpty)
    #expect(picked("i don't know what they're doing", from: ["Donat", "Theron"]).isEmpty)
    // Another language is not judged by English words or English sounds.
    #expect(picked("shawn llega hoy", from: ["Sean"], language: "es").isEmpty)
  }

  @Test("Names are found inside text whose words are not separated")
  func findsNamesWhereWordsAreJoined() {
    let names = ["田中", "민수", "PostHog", "Sean"]
    #expect(picked("田中さんに送ってください", from: names, language: "ja") == ["田中"])
    #expect(picked("민수에게 보내 주세요", from: names, language: "ko") == ["민수"])
    #expect(picked("これはPostHogの画面です", from: names, language: "ja") == ["PostHog"])
    #expect(picked("これはPostHokの画面です", from: names, language: "ja") == ["PostHog"])
    #expect(picked("明日のmarketing会議です", from: ["Mark"], language: "ja").isEmpty)
  }

  @Test("A part number is not a sound-alike of another one")
  func numbersDoNotSoundAlike() {
    #expect(picked("please order part a9876 today", from: ["A1234"]).isEmpty)
    #expect(picked("please order part a1234 today", from: ["A1234"]) == ["A1234"])
  }

  @Test("The closest word comes first, and an empty dictation picks nothing")
  func closestFirstAndEmpty() {
    let names = ["Stephan", "Stefan"]
    #expect(picked("ask stefan", from: names) == ["Stefan", "Stephan"])
    #expect(picked("  \n ", from: names).isEmpty)
    #expect(picked("ask stefan", from: []).isEmpty)
  }

  @Test("One very long entry does not keep out a later one that fits")
  func oversizedEntryIsSkipped() throws {
    let long = CustomWordEntry(
      word: "Zephyrly", aliases: (1...200).map { "zephyrly spelled way number \($0)" })
    let short = CustomWordEntry(word: "Qualtrics")
    let block = try #require(
      CustomVocabularyFormatter.render(
        [long, short], for: "zephyrly and qualtrics", language: "en"))
    #expect(block.contains("- Qualtrics"))
    #expect(!block.contains("- Zephyrly"))
    #expect(block.count <= 2000)
  }
}
