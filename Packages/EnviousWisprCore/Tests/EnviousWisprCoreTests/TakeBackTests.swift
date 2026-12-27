import Testing

@testable import EnviousWisprCore

/// Made-up sentences.
struct TakeBackTests {
  private static let lunch = "Let's have lunch at the Italian place, never mind, let's get tacos."

  @Test(arguments: [
    (lunch, "Let's get tacos."),
    ("Let's have lunch at the Italian place. Never mind, let's get tacos.", "Let's get tacos."),
    ("Let's have lunch at the Italian place never mind let's get tacos", "Let's get tacos."),
    ("We should meet at the library on Monday, actually, at the pool.", "Meet at the pool."),
    ("Ask Peter from the front desk to review it, I mean Paula.", "Ask Paula."),
    ("Send the whole report to the team on the tenth, no, the twelfth.", "Send the twelfth."),
    (
      "The budget is three thousand, make that three thousand five hundred.",
      "The budget is 3,500."
    ),
    (
      "Paint the fence behind the old garage green, scratch that, paint it gray.",
      "Paint it gray."
    ),
  ])
  func theEditOfWordsTakenBackIsExplained(dictation: String, answer: String) {
    #expect(TakeBack.explains(answer, of: dictation))
  }

  @Test(arguments: [
    // Cut off.
    (lunch, "Let's get"),
    (lunch, "Let's have lunch at the"),
    (lunch, "Let's."),
    ("Park behind the library, never mind, park at the school.", "Park at the."),
    // Made up, or answered instead of edited.
    (lunch, "Sounds good, see you there."),
    (lunch, "Let's get burritos."),
    // The part that replaced is gone.
    (lunch, "Let's have lunch."),
    // Nothing was taken back.
    ("Let's have lunch at the Italian place on the corner and then get tacos.", "Get tacos."),
    // A cue early on does not excuse losing what follows.
    (
      "I actually think we should ship it on Friday. Also book the flight for Monday morning.",
      "Book the flight for Monday morning."
    ),
    // A long dictation that comes back as one line.
    (
      String(repeating: "The crew will load the van before breakfast. ", count: 6)
        + "Call Sam, never mind, call Ana.",
      "Call Ana."
    ),
  ])
  func anythingElseThatIsShortIsNot(dictation: String, answer: String) {
    #expect(!TakeBack.explains(answer, of: dictation))
  }

  @Test func theCloudCheckKeepsTheEditAndStillRefusesACutOffAnswer() {
    #expect(EnviousOutputFilter.filter(input: Self.lunch, output: "Let's get tacos.").accepted)
    #expect(!EnviousOutputFilter.filter(input: Self.lunch, output: "Let's get").accepted)
  }
}
