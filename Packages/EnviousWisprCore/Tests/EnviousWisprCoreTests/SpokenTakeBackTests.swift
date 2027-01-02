import Testing

@testable import EnviousWisprCore

/// Made-up sentences.
struct SpokenTakeBackTests {
  private static let lunch = "Let's have lunch at the Italian place, never mind, let's get tacos."

  @Test(arguments: [
    (lunch, "Let's get tacos."),
    ("Let's have lunch at the Italian place. Never mind, let's get tacos.", "Let's get tacos."),
    ("Let's have lunch at the Italian place never mind let's get tacos", "Let's get tacos."),
    (
      "We should meet at the library on Monday, actually, at the pool.",
      "We should meet at the pool."
    ),
    (
      "Let's meet on Tuesday at the office by the river. No, Wednesday.",
      "Let's meet on Wednesday."
    ),
    ("Ask Peter from the front desk to review it, I mean Paula.", "Ask Paula."),
    ("The ticket at the door costs $150, make that $1.50.", "The ticket at the door costs $1.50."),
    ("Send the whole report to the team on the tenth, no, the twelfth.", "Send the twelfth."),
    (
      "The budget is three thousand, make that three thousand five hundred.",
      "The budget is 3,500."
    ),
    (
      "Paint the fence behind the old garage green, scratch that, paint it gray.",
      "Paint it gray."
    ),
    ("Call the front desk to confirm the appointment, no wait, text Sam.", "Text Sam."),
    ("Call the front desk to confirm the appointment, no, wait, text Sam.", "Text Sam."),
    (
      "Call the front desk to confirm the appointment. Actually, never mind, text Sam.", "Text Sam."
    ),
    ("Call the front desk to confirm the appointment. Actually no, text Sam.", "Text Sam."),
    ("Please email it, or rather print it, maybe better upload it.", "Please upload it."),
    (
      "Only the parents can sit in the front row tonight, let me rephrase. It is reserved.",
      "It is reserved."
    ),
    (
      "Only the parents can sit in the front row tonight. Let me rephrase that. It is reserved.",
      "It is reserved."
    ),
    (
      "Only the parents can sit in the front row tonight. Let me start over. It is reserved.",
      "It is reserved."
    ),
    ("Bring the folding chairs up from the storage room, or sorry, bring two.", "Bring two."),
    ("For the party we could hang a few of the no. Keep the hall plain.", "Keep the hall plain."),
    ("The code we use at the back door is four two seven, no wait, four two nine.", "429."),
    (
      "The bus to the airport leaves at eight fifteen, scratch that, eight fifty.",
      "8:50."
    ),
  ])
  func theEditOfWordsTakenBackIsExplained(dictation: String, answer: String) {
    #expect(SpokenTakeBack.explains(answer, of: dictation))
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
    // A plan to repeat something, not a new start.
    (
      "The line to the workshop kept cutting out today. Let me say that again when Dad is back.",
      "When Dad is back."
    ),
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
    // A "not" lost reverses it.
    (
      "Send a reminder to everyone in the office before lunch, never mind, do not call Ana.",
      "Do call Ana."
    ),
    // The "no" that replaced is lost.
    (
      "Please tell the customers that they can request a refund anytime, never mind, no refunds are allowed.",
      "Refunds are allowed."
    ),
    // The old price, out of the parts of the new one.
    (
      "The price on the draft invoice for the customer is $150, make that $1.50.",
      "The price is $150."
    ),
    // A sign, a unit or a currency changed or lost.
    (
      "Set the freezer by the loading dock to 5 degrees, scratch that, set it to -5 degrees.",
      "Set it to 5 degrees."
    ),
    (
      "The deposit for the hall is 500 dollars, make that 50% of the total.",
      "The deposit for the hall is 50 of the total."
    ),
    ("The ticket at the door costs $150, make that £150.", "The ticket at the door costs $150."),
    (
      "Order the large frames for the front window today, make that 1/2.",
      "Order the large frames for the front window today 12."
    ),
    // Words said later must not stand in for an earlier instruction that is gone.
    (
      "Email Sam the invoice. Print the revised receipt and the corrected invoice and leave them on the desk, never mind, email Sam the receipt and email Ana the invoice.",
      "Email Sam the receipt and email Ana the invoice."
    ),
    // The old amount.
    ("The budget is three thousand, make that three thousand five hundred.", "The budget is 3000."),
    // A separate instruction before the corrected one is lost.
    (
      "Please call the client to confirm tomorrow's appointment. Text Dave, never mind, text Sam.",
      "Text Sam."
    ),
  ])
  func anythingElseThatIsShortIsNot(dictation: String, answer: String) {
    #expect(!SpokenTakeBack.explains(answer, of: dictation))
  }

  @Test func aFinishedSentenceWasNotLeftUnfinished() {
    let answer = "I can see the sign."
    let finished = "Is it open? Never mind, " + answer
    #expect(SpokenTakeBack.explains(answer, of: finished))
    #expect(!SpokenTakeBack.explains(answer, of: finished, leftUnfinished: true))
    #expect(
      SpokenTakeBack.explains(answer, of: "Is the, never mind, " + answer, leftUnfinished: true))
  }

  @Test func aSignedNumberKeptAsSaidIsAccepted() {
    #expect(
      SpokenTakeBack.explains(
        "Set it to -5 degrees.",
        of: "Set the freezer to 5 degrees, scratch that, set it to -5 degrees."))
  }

  @Test func theCloudCheckKeepsTheEditAndStillRefusesACutOffAnswer() {
    #expect(EnviousOutputFilter.filter(input: Self.lunch, output: "Let's get tacos.").accepted)
    #expect(!EnviousOutputFilter.filter(input: Self.lunch, output: "Let's get").accepted)
  }

  @Test func shortenedChineseDoesNotExplainsOrTrap() {
    #expect(
      !SpokenTakeBack.explains(
        "讨论计划",
        of: "我们明天上午九点在三楼大会议室讨论新产品的发布计划"))
  }
}
