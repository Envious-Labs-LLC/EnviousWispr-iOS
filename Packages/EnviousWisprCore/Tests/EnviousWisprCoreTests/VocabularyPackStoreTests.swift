import Foundation
import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("VocabularyPackStore", .serialized)
  struct VocabularyPackStoreTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
      let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }
      try body(folder)
    }

    @Test("all five bundled packs resolve and decode with valid example terms")
    func allFivePacksDecodeCleanly() {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      let store = VocabularyPackStore()
      #expect(store.availablePackIDs() == VocabularyPackID.allCases)

      for pack in VocabularyPackID.allCases {
        let entries = store.entries(for: pack)
        #expect(!entries.isEmpty, "Expected entries for \(pack.rawValue)")
        let words = Set(entries.map(\.word))
        for example in pack.exampleTerms {
          #expect(words.contains(example), "Missing example \(example) in \(pack.rawValue)")
        }
      }
    }

    @Test("settings default to all packs off and ignore corrupt or unknown values")
    func settingsDefaultsAndResilience() throws {
      let defaults = VocabularyPackSettings()
      #expect(defaults.enabled.isEmpty)

      try withFolder { folder in
        let store = VocabularyPackSettingsStore(rootURL: folder)
        #expect(store.read().enabled.isEmpty)

        let file = folder.appendingPathComponent("vocabulary-packs.json")
        try Data("{ bad json".utf8).write(to: file)
        #expect(store.read().enabled.isEmpty)

        try Data(#"{"enabled":["tech","unknown-pack","names"]}"#.utf8).write(to: file)
        #expect(store.read().enabled == [.tech, .names])
      }
    }

    @Test("settings persist round-trip and toggle atomically")
    func settingsPersistence() throws {
      try withFolder { folder in
        let store = VocabularyPackSettingsStore(rootURL: folder)

        let afterEnable = try store.setEnabled(.tech, isOn: true)
        #expect(afterEnable.enabled == [.tech])
        #expect(store.read().enabled == [.tech])

        let afterSecond = try store.setEnabled(.medical, isOn: true)
        #expect(afterSecond.enabled == [.tech, .medical])

        let afterDisable = try store.setEnabled(.tech, isOn: false)
        #expect(afterDisable.enabled == [.medical])
        #expect(store.read().enabled == [.medical])
      }
    }

    @Test("lazy-loads only enabled packs and releases cache on clearCache and TextCleanup.rest")
    func lazyLoadingAndCacheClearing() throws {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      try withFolder { folder in
        let settingsStore = VocabularyPackSettingsStore(rootURL: folder)
        let packStore = VocabularyPackStore()

        // When all packs are off, zero packs are decoded or cached.
        #expect(settingsStore.enabledPackWords(using: packStore).isEmpty)
        #expect(VocabularyPackStore.cachedPackCount == 0)

        try settingsStore.setEnabled(.tech, isOn: true)
        let loaded = settingsStore.enabledPackWords(using: packStore)
        #expect(!loaded.isEmpty)
        #expect(VocabularyPackStore.cachedPackCount == 1)

        VocabularyPackStore.clearCache()
        #expect(VocabularyPackStore.cachedPackCount == 0)

        _ = settingsStore.enabledPackWords(using: packStore)
        #expect(VocabularyPackStore.cachedPackCount == 1)

        TextCleanup.rest()
        #expect(VocabularyPackStore.cachedPackCount == 0)
      }
    }

    @Test("pack words fix mishearings while user dictionary entries always take priority")
    func textCleanupPackCorrectionAndUserOverride() throws {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      let techWords = VocabularyPackStore().entries(for: .tech)
      let options = TextCleanupOptions(language: "en")

      let withPackOnly = TextCleanup(packWords: techWords, options: options)
      #expect(withPackOnly.clean("Check njenx logs.") == "Check nginx logs.")
      #expect(withPackOnly.clean("We ran dickerfile locally.") == "We ran Dockerfile locally.")

      // User word claiming the same alias wins over the pack.
      let withUserOverride = TextCleanup(
        dictionary: [CustomWordEntry(word: "MyProxy", aliases: ["njenx"])],
        packWords: techWords,
        options: options
      )
      #expect(withUserOverride.clean("Check njenx logs.") == "Check MyProxy logs.")

      // User word protecting the exact spelling keeps packs from rewriting it.
      let withUserCanonical = TextCleanup(
        dictionary: [CustomWordEntry(word: "njenx")],
        packWords: techWords,
        options: options
      )
      #expect(withUserCanonical.clean("Check njenx logs.") == "Check njenx logs.")
    }

    @Test("personal fuzzy match beats exact pack alias")
    func userFuzzyBeatsExactPackAlias() {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      let namesWords = VocabularyPackStore().entries(for: .names)
      let cleanup = TextCleanup(
        dictionary: [CustomWordEntry(word: "Clark")],
        packWords: namesWords,
        options: TextCleanupOptions(language: "en-US")
      )
      #expect(cleanup.clean("Send it to clarka") == "Send it to Clark")

      let packOnly = TextCleanup(
        packWords: namesWords,
        options: TextCleanupOptions(language: "en-US")
      )
      #expect(packOnly.clean("Send it to clarka") == "Send it to Clarke")
    }

    @Test("packs apply only to English routes and leave Italian and Spanish untouched")
    func nonEnglishRoutesIgnorePacks() {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      let store = VocabularyPackStore()
      let legalWords = store.entries(for: .legal)
      let brandWords = store.entries(for: .brands)

      let italian = TextCleanup(
        packWords: legalWords,
        options: TextCleanupOptions(language: "it-IT")
      )
      #expect(
        italian.clean("Il totale è diviso in tre parti.") == "Il totale è diviso in tre parti."
      )

      let spanish = TextCleanup(
        packWords: brandWords,
        options: TextCleanupOptions(language: "es-ES")
      )
      #expect(spanish.clean("Los datos revelan algo.") == "Los datos revelan algo.")

      let englishLegal = TextCleanup(
        packWords: legalWords,
        options: TextCleanupOptions(language: "en-US")
      )
      #expect(englishLegal.clean("That is a diviso.") == "That is a devise.")

      let englishBrands = TextCleanup(
        packWords: brandWords,
        options: TextCleanupOptions(language: "en-US")
      )
      #expect(englishBrands.clean("Try revelan today.") == "Try Revlon today.")
    }

    @Test("CustomDictionaryStore stays isolated from enabled vocabulary packs")
    func customDictionaryExcludesPackTerms() throws {
      VocabularyPackStore.clearCache()
      defer { VocabularyPackStore.clearCache() }

      try withFolder { folder in
        let dictionary = CustomDictionaryStore(rootURL: folder)
        _ = try dictionary.add(word: "EnviousWispr")

        let packSettings = VocabularyPackSettingsStore(rootURL: folder)
        try packSettings.setEnabled(.tech, isOn: true)

        let storedWords = try dictionary.readCleanupEntries()
        #expect(storedWords.map(\.word) == ["EnviousWispr"])
        #expect(!storedWords.contains(where: { $0.word == "Dockerfile" }))
      }
    }
  }
}
