import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SettingsSearchCatalog")
struct SettingsSearchCatalogTests {
  @Test("covers every SettingsSearchDestination with unique non-empty entries and zero dashes")
  func catalogCoversAllDestinationsAndHasCleanCopy() {
    let allDestinations: Set<SettingsSearchDestination> = [
      .anywhere,
      .language,
      .typing,
      .appearance,
      .microphone,
      .otherAudio,
      .silenceStop,
      .selfLearning,
      .setupCheck,
      .bluetoothGuide,
      .whatsNew,
      .transcribeFile,
      .vocabularyPacks,
      .help,
      .acknowledgements,
      .tabHome,
      .tabDictionary,
      .tabAIPolish,
    ]
    let covered = Set(SettingsSearchCatalog.all.map(\.destination))
    #expect(covered == allDestinations)

    let inlineDestinations: Set<SettingsSearchDestination> = [
      .appearance, .otherAudio, .silenceStop,
    ]
    let inlineIDs = inlineDestinations.compactMap(\.inlineScrollID)
    #expect(inlineIDs.count == inlineDestinations.count)
    #expect(Set(inlineIDs).count == inlineDestinations.count)
    for destination in allDestinations.subtracting(inlineDestinations) {
      #expect(destination.inlineScrollID == nil)
    }

    for destination in allDestinations {
      switch destination.route {
      case .scrollInline(let id):
        #expect(inlineDestinations.contains(destination))
        #expect(destination.inlineScrollID == id)
        #expect(destination.route.accessorySymbol == "arrow.down.circle")
      case .switchTab:
        #expect(destination.route.accessorySymbol == "arrow.up.right")
      case .push(let pushed):
        #expect(pushed == destination)
        #expect(destination.route.accessorySymbol == "chevron.right")
      }
    }

    let ids = SettingsSearchCatalog.all.map(\.id)
    #expect(Set(ids).count == ids.count)

    for entry in SettingsSearchCatalog.all {
      #expect(!entry.id.isEmpty)
      #expect(!entry.title.isEmpty)
      #expect(!entry.subtitle.isEmpty)
      #expect(!entry.symbol.isEmpty)
      #expect(!entry.keywords.isEmpty)
      for text in [entry.title, entry.subtitle] + entry.keywords {
        #expect(!text.contains("\u{2014}"))
        #expect(!text.contains("\u{2013}"))
      }
    }
  }

  @Test(
    "empty, whitespace, and punctuation-only queries return no results while hyphenated tokens still match"
  )
  func emptyAndPunctuationQueriesReturnEmpty() throws {
    #expect(SettingsSearchCatalog.search("").isEmpty)
    #expect(SettingsSearchCatalog.search("   \n\t  ").isEmpty)
    #expect(SettingsSearchCatalog.search(",").isEmpty)
    #expect(SettingsSearchCatalog.search(", ").isEmpty)
    #expect(SettingsSearchCatalog.search("-").isEmpty)
    #expect(SettingsSearchCatalog.search(" - ").isEmpty)

    let eg1 = SettingsSearchCatalog.search("eg-1")
    #expect(try #require(eg1.first).destination == .tabAIPolish)
  }

  @Test(
    "normalizes curly apostrophes and hyphens consistently across query, title, subtitle, and keywords"
  )
  func normalizesCurlyApostrophesAndHyphens() throws {
    let curlyWhatsNew = SettingsSearchCatalog.search("What\u{2019}s new")
    #expect(try #require(curlyWhatsNew.first).destination == .whatsNew)

    let hyphenHandsFree = SettingsSearchCatalog.search("hands-free")
    #expect(try #require(hyphenHandsFree.first).destination == .silenceStop)

    let nonBreakingHandsFree = SettingsSearchCatalog.search("hands\u{2011}free")
    #expect(try #require(nonBreakingHandsFree.first).destination == .silenceStop)

    let nonBreakingEG1 = SettingsSearchCatalog.search("EG\u{2011}1")
    #expect(try #require(nonBreakingEG1.first).destination == .tabAIPolish)
  }

  @Test("synonym and exact control queries rank expected destinations first")
  func synonymQueriesRankExpectedDestinationsFirst() throws {
    let cases: [(query: String, expected: SettingsSearchDestination)] = [
      ("dark", .appearance),
      ("turn down", .otherAudio),
      ("podcast", .otherAudio),
      ("music", .otherAudio),
      ("keep playing", .otherAudio),
      ("other audio", .otherAudio),
      ("silence", .silenceStop),
      ("auto stop", .silenceStop),
      ("stop dictation", .silenceStop),
      ("Auto-stop on silence", .silenceStop),
      ("vibration", .typing),
      ("swipe typing", .typing),
      ("glide", .typing),
      ("smart punctuation", .typing),
      ("smart quotes", .typing),
      ("smart dashes", .typing),
      ("api key", .tabAIPolish),
      ("learned", .selfLearning),
      ("backslash", .tabDictionary),
      ("export words", .tabDictionary),
      ("Export plain text", .tabDictionary),
      ("Polish again", .tabHome),
      ("Keep loaded in app", .tabAIPolish),
      ("Email us", .help),
      ("action button", .anywhere),
      ("privacy", .help),
      ("license", .acknowledgements),
      ("history", .tabHome),
      ("language", .language),
      ("microphone", .microphone),
      ("audio input", .microphone),
      ("usb", .microphone),
      ("built in", .microphone),
      ("keep model in memory", .tabAIPolish),
      // Wave E-H destinations and features
      ("check setup", .setupCheck),
      ("diagnostics", .setupCheck),
      ("bluetooth", .bluetoothGuide),
      ("airpods", .bluetoothGuide),
      ("what's new", .whatsNew),
      ("release notes", .whatsNew),
      ("transcribe", .transcribeFile),
      ("subtitles", .transcribeFile),
      ("srt", .transcribeFile),
      ("vocabulary packs", .vocabularyPacks),
      ("medical", .vocabularyPacks),
      ("legal", .vocabularyPacks),
      ("hands free", .silenceStop),
      ("uk", .language),
      ("british", .language),
      ("en-gb", .language),
      ("retry", .language),
      ("offline", .language),
      ("insert last", .typing),
      ("emoji panel", .typing),
      ("lock screen", .anywhere),
      ("standby", .anywhere),
      ("voice note", .anywhere),
      ("casual mode", .tabAIPolish),
      ("spoken emoji", .tabAIPolish),
      ("say punctuation", .tabAIPolish),
      ("keep unsent recordings", .tabHome),
      ("playback", .tabHome),
      ("dictate without ai polish", .tabHome),
      ("contacts", .tabDictionary),
      ("quick add", .tabDictionary),
      ("heard as suggestions", .tabDictionary),
      ("day", .tabDictionary),
      ("month", .tabDictionary),
      ("year", .tabDictionary),
      ("setup info", .help),
      ("copy setup info", .help),
    ]

    for testCase in cases {
      let results = SettingsSearchCatalog.search(testCase.query)
      let first = try #require(results.first, "No match for query \(testCase.query)")
      #expect(first.destination == testCase.expected, "Unexpected top hit for \(testCase.query)")
    }
  }

  @Test("devices without Action button hide Action button keyword and copy")
  func actionButtonGatingMatchesDeviceCapability() throws {
    #expect(SettingsSearchCatalog.search("action button", hasActionButton: false).isEmpty)

    let controlCenter = SettingsSearchCatalog.search("control center", hasActionButton: false)
    let entry = try #require(controlCenter.first)
    #expect(entry.destination == .anywhere)
    #expect(entry.subtitle == "Use Control Center or a widget")
  }

  @Test("whitespace-tokenized AND matching requires every token")
  func whitespaceTokenizedAndMatching() {
    let exactMatch = SettingsSearchCatalog.search("double space")
    #expect(exactMatch.map(\.destination) == [.typing])

    let crossFieldMatch = SettingsSearchCatalog.search("eg-1 cleanup")
    #expect(crossFieldMatch.map(\.destination) == [.tabAIPolish])

    let unmatched = SettingsSearchCatalog.search("vibration nonexistent")
    #expect(unmatched.isEmpty)
  }

  @Test("case-insensitive exact and prefix title matches rank first")
  func exactAndPrefixTitleMatchesRankFirst() throws {
    let typing = SettingsSearchCatalog.search("TYPING")
    #expect(try #require(typing.first).destination == .typing)

    let appearance = SettingsSearchCatalog.search("Appear")
    #expect(try #require(appearance.first).destination == .appearance)

    let polish = SettingsSearchCatalog.search("polish")
    #expect(try #require(polish.first).destination == .tabAIPolish)
  }
}
