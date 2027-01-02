import Testing

@testable import EnviousWisprCore

struct OutputFilterGuardTests {
  @Test func rejectsTruncatedUnsegmentedScriptInputsAtTwentyFiveScalars() {
    let japanese25 = "明日の午後に会議室で新しいデザイン案を話し合います"
    #expect(japanese25.unicodeScalars.count { !$0.properties.isWhitespace } == 25)

    let truncatedJa = EnviousOutputFilter.filter(input: japanese25, output: "話し合います")
    #expect(!truncatedJa.accepted)
    #expect(truncatedJa.fallbackReason == .outputRejected)
    #expect(truncatedJa.guardTripped == "aggressive_shortening_guard")
    #expect(truncatedJa.text == japanese25)

    let chinese25 = "我们明天上午九点在三楼大会议室讨论新产品的发布计划"
    #expect(chinese25.unicodeScalars.count { !$0.properties.isWhitespace } == 25)
    let truncatedZh = EnviousOutputFilter.filter(input: chinese25, output: "讨论发布计划")
    #expect(!truncatedZh.accepted)
    #expect(truncatedZh.fallbackReason == .outputRejected)
    #expect(truncatedZh.guardTripped == "aggressive_shortening_guard")

    let thaiLong = "พรุ่งนี้เช้าเราจะมีประชุมเรื่องแผนงานใหม่ที่ห้องประชุมใหญ่"
    let truncatedTh = EnviousOutputFilter.filter(input: thaiLong, output: "ประชุม")
    #expect(!truncatedTh.accepted)
    #expect(truncatedTh.fallbackReason == .outputRejected)
    #expect(truncatedTh.guardTripped == "aggressive_shortening_guard")

    let spacedChinese = "我们明天上午九点在三楼大会议室讨论， 请带好相关材料"
    #expect(UnsegmentedScriptGuard.nonWhitespaceScalarCount(in: spacedChinese) == 25)
    let truncatedSpacedZh = EnviousOutputFilter.filter(input: spacedChinese, output: "讨论材料")
    #expect(!truncatedSpacedZh.accepted)
    #expect(truncatedSpacedZh.guardTripped == "aggressive_shortening_guard")

    let mixedLatinCJK = "API 文档今天下午五点前在会议室讨论新产品的发布计划"
    #expect(mixedLatinCJK.count == 27)
    #expect(UnsegmentedScriptGuard.nonWhitespaceScalarCount(in: mixedLatinCJK) == 26)
    let truncatedMixed = EnviousOutputFilter.filter(input: mixedLatinCJK, output: "API 文档")
    #expect(!truncatedMixed.accepted)
    #expect(truncatedMixed.guardTripped == "aggressive_shortening_guard")

    let tibetan = "སང་ཉིན་ཞོགས་པ་ཆུ་ཚོད་དགུ་པར་ཚོགས་ཁང་ནང་དུ་ཚོགས་འདུ་ཚོགས་རྒྱུ་ཡིན།"
    let truncatedBo = EnviousOutputFilter.filter(input: tibetan, output: "ཚོགས་འདུ།")
    #expect(!truncatedBo.accepted)
    #expect(truncatedBo.guardTripped == "aggressive_shortening_guard")

    // Mixed English+Japanese dropping the entire English sentence still trips the 40% count floor.
    let droppedJapaneseClause = "今日は午後の会議で新しいデザイン案について全員で話し合います。"
    let mixedEnglishJapanese =
      "I can set up the room if you bring the slides. \(droppedJapaneseClause)"
    let rejectedMixed1 = EnviousOutputFilter.filter(
      input: mixedEnglishJapanese, output: droppedJapaneseClause)
    #expect(!rejectedMixed1.accepted)
    #expect(rejectedMixed1.guardTripped == "aggressive_shortening_guard")

    let mixedConferenceJapanese =
      "Please set up the conference room and bring the slides. \(droppedJapaneseClause)"
    let rejectedMixed2 = EnviousOutputFilter.filter(
      input: mixedConferenceJapanese, output: droppedJapaneseClause)
    #expect(!rejectedMixed2.accepted)
    #expect(rejectedMixed2.guardTripped == "aggressive_shortening_guard")
  }

  @Test func acceptsCleanUnsegmentedEditsAndShortInputs() {
    let japanese = "明日の午後に会議室で新しいデザイン案を話し合います"
    let cleanJa = EnviousOutputFilter.filter(
      input: japanese, output: "明日の午後に会議室で新しいデザイン案を話し合います。")
    #expect(cleanJa.accepted)
    #expect(cleanJa.fallbackReason == nil)
    #expect(cleanJa.guardTripped == nil)

    let chinese = "我们明天上午九点在三楼大会议室讨论新产品的发布计划"
    let cleanZh = EnviousOutputFilter.filter(
      input: chinese, output: "我们明天上午九点在三楼大会议室讨论新产品的发布计划。")
    #expect(cleanZh.accepted)

    let mixedLatinCJK = "API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划"
    let cleanMixed = EnviousOutputFilter.filter(
      input: mixedLatinCJK,
      output: "API 文档今天下午五点前在三楼大会议室讨论新产品的发布计划。")
    #expect(cleanMixed.accepted)

    // Fewer than 25 non-whitespace scalars in unsegmented script does not trip guard.
    let shortJa = "明日の会議は十時です"
    let shortResult = EnviousOutputFilter.filter(input: shortJa, output: "十時")
    #expect(shortResult.accepted)

    // Short English with an incidental CJK term stays on the spaced character-count path (< 30).
    let shortEnglishWithCJK = "Send the draft to 東京"
    #expect(shortEnglishWithCJK.count < 30)
    #expect(EnviousOutputFilter.filter(input: shortEnglishWithCJK, output: "Send.").accepted)
  }

  @Test func preservesSpacedLengthBehaviorAndTranscriptTagBehavior() {
    // Spaced English below 30 chars does not trip aggressive_shortening_guard.
    let shortEnglish = "Send the short draft today."
    #expect(shortEnglish.count < 30)
    #expect(EnviousOutputFilter.filter(input: shortEnglish, output: "Send.").accepted)

    // Spaced English >= 30 chars truncated < 40% trips guard unless SpokenTakeBack explains.
    let longEnglish = "Please send the finalized report to Sam today."
    let rejected = EnviousOutputFilter.filter(input: longEnglish, output: "Send it.")
    #expect(!rejected.accepted)
    #expect(rejected.guardTripped == "aggressive_shortening_guard")

    let takeBack = "Let's have lunch at the Italian place, never mind, let's get tacos."
    let explained = EnviousOutputFilter.filter(input: takeBack, output: "Let's get tacos.")
    #expect(explained.accepted)

    // strippingLLMPreamble preserves literal <transcript> tags.
    let tagged = EnviousOutputFilter.filter(
      input: "keep <transcript>foo</transcript> intact please",
      output: "Here is your cleaned text:\nKeep <transcript>foo</transcript> intact please.")
    #expect(tagged.accepted)
    #expect(tagged.text == "Keep <transcript>foo</transcript> intact please.")
  }
}
