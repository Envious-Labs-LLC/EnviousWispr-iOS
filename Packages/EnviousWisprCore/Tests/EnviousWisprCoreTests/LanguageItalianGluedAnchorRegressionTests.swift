import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("Italian Glued Anchor Regression", .serialized)
  struct LanguageItalianGluedAnchorRegressionTests {

    @Test("Italian singular elided glued anchors reject invalid plural/24h hour all’13 e mezza")
    func invalidGluedAnchor13() throws {
      let engine = InverseTextNormalizer()
      let it = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "it"))

      #expect(engine.normalize("all’13 e mezza", language: it) == "all’13 e mezza")
      #expect(engine.normalize("all'13 e mezza", language: it) == "all'13 e mezza")
    }
  }
}
