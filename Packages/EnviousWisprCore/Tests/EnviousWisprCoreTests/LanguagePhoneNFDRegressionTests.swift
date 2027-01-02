import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("NFD Phone Trigger Regression", .serialized)
  struct LanguagePhoneNFDRegressionTests {

    @Test("NFD decomposed phone triggers convert like their NFC equivalents")
    func decomposedPhoneTriggers() throws {
      let engine = InverseTextNormalizer()
      let es = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "es"))
      let it = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "it"))

      #expect(
        engine.normalize("Mi número es ma\u{0301}s 34 612 34 56 78.", language: es)
          == "Mi número es +34 612 34 56 78.")
      #expect(
        engine.normalize("Chiamami al piu\u{0300} 39 347 1234567.", language: it)
          == "Chiamami al +39 347 123 4567.")
    }
  }
}
