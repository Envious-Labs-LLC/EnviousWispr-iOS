import XCTest

@MainActor final class VoiceNoteLockScreenTests: XCTestCase {
  func testReadyWithoutNotesShowsPromptAndRecordAction() {
    let presentation = VoiceNoteLockScreen.presentation(for: .ready, notes: [])

    XCTAssertEqual(presentation.action, .record)
    XCTAssertEqual(presentation.circularSymbol, "mic.fill")
    XCTAssertEqual(presentation.circularWord, "Record")
    XCTAssertEqual(presentation.circularAccessibilityLabel, "Record a voice note")
    XCTAssertEqual(presentation.rectangularTitle, "Voice note")
    XCTAssertEqual(presentation.rectangularDetail, VoiceNoteLockScreen.emptyPrompt)
    XCTAssertNil(presentation.listeningSince)
    XCTAssertFalse(presentation.isEnding)
    XCTAssertNil(presentation.savedNote)
    XCTAssertFalse(presentation.showsSavedBadge)
    XCTAssertFalse(presentation.isSensitive)
  }

  func testReadyWithWhitespaceOnlyNotesFallsBackToPrompt() {
    let blank = VoiceNote.Note(id: UUID(), text: " \n\t  ", madeAt: .now)
    let presentation = VoiceNoteLockScreen.presentation(for: .ready, notes: [blank])

    XCTAssertEqual(presentation.action, .record)
    XCTAssertEqual(presentation.rectangularTitle, "Voice note")
    XCTAssertEqual(presentation.rectangularDetail, VoiceNoteLockScreen.emptyPrompt)
    XCTAssertNil(presentation.savedNote)
    XCTAssertFalse(presentation.isSensitive)
  }

  func testReadyWithNoteShowsNewestNonEmptyNoteSensitively() {
    let blank = VoiceNote.Note(id: UUID(), text: "   \n ", madeAt: .now)
    let note = VoiceNote.Note(
      id: UUID(),
      text: "Call the landlord. Boiler service is Thursday morning.",
      madeAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    let presentation = VoiceNoteLockScreen.presentation(for: .ready, notes: [blank, note])

    XCTAssertEqual(presentation.action, .record)
    XCTAssertEqual(presentation.circularSymbol, "mic.fill")
    XCTAssertEqual(presentation.rectangularTitle, "Call the landlord.")
    XCTAssertNil(presentation.rectangularDetail)
    XCTAssertEqual(presentation.savedNote, note)
    XCTAssertFalse(presentation.showsSavedBadge)
    XCTAssertTrue(presentation.isSensitive)
  }

  func testStartingMapsToStayAndIsSensitive() {
    let presentation = VoiceNoteLockScreen.presentation(for: .starting(.now), notes: [])

    XCTAssertEqual(presentation.action, .stay)
    XCTAssertEqual(presentation.circularWord, "Starting")
    XCTAssertEqual(presentation.rectangularTitle, "Starting")
    XCTAssertEqual(presentation.rectangularDetail, "Getting microphone ready")
    XCTAssertNil(presentation.listeningSince)
    XCTAssertTrue(presentation.isSensitive)
  }

  func testListeningMapsToFinishWithTimerAndSensitiveWords() {
    let since = Date(timeIntervalSince1970: 1_700_000_100)
    let emptyListening = VoiceNoteLockScreen.presentation(
      for: .listening(since: since, isEnding: false, words: "", voice: []),
      notes: []
    )
    XCTAssertEqual(emptyListening.action, .finish)
    XCTAssertEqual(emptyListening.circularSymbol, "stop.fill")
    XCTAssertEqual(emptyListening.circularWord, "Stop")
    XCTAssertEqual(emptyListening.listeningSince, since)
    XCTAssertFalse(emptyListening.isEnding)
    XCTAssertEqual(emptyListening.rectangularTitle, "Listening")
    XCTAssertEqual(emptyListening.rectangularDetail, "Tap to finish")
    XCTAssertTrue(emptyListening.isSensitive)

    let endingListening = VoiceNoteLockScreen.presentation(
      for: .listening(since: since, isEnding: true, words: "Pick up\noat milk", voice: [0.4]),
      notes: []
    )
    XCTAssertEqual(endingListening.action, .finish)
    XCTAssertEqual(endingListening.listeningSince, since)
    XCTAssertTrue(endingListening.isEnding)
    XCTAssertEqual(endingListening.rectangularTitle, "Ending soon")
    XCTAssertEqual(endingListening.rectangularDetail, "Pick up oat milk")
    XCTAssertTrue(endingListening.isSensitive)
  }

  func testWritingMapsToStayAndPreservesStaticWritingCopy() {
    let quietWriting = VoiceNoteLockScreen.presentation(
      for: .writing(.now, words: "   "),
      notes: []
    )
    XCTAssertEqual(quietWriting.action, .stay)
    XCTAssertEqual(quietWriting.circularWord, "Writing")
    XCTAssertEqual(quietWriting.rectangularTitle, "Writing...")
    XCTAssertEqual(quietWriting.rectangularDetail, "Tidying up your note")
    XCTAssertNil(quietWriting.listeningSince)
    XCTAssertTrue(quietWriting.isSensitive)

    let wordedWriting = VoiceNoteLockScreen.presentation(
      for: .writing(.now, words: "Book the back room for eight people."),
      notes: []
    )
    XCTAssertEqual(wordedWriting.action, .stay)
    XCTAssertEqual(wordedWriting.rectangularTitle, "Writing...")
    XCTAssertEqual(wordedWriting.rectangularDetail, "Book the back room for eight people.")
    XCTAssertTrue(wordedWriting.isSensitive)
  }

  func testSavedWithAndWithoutNotesMapsToRecordAndMarksBadge() {
    let note = VoiceNote.Note(
      id: UUID(),
      text: "Send insurance papers before Friday.",
      madeAt: .now
    )
    let withNote = VoiceNoteLockScreen.presentation(for: .saved(.now), notes: [note])
    XCTAssertEqual(withNote.action, .record)
    XCTAssertEqual(withNote.circularSymbol, "checkmark")
    XCTAssertEqual(withNote.circularWord, "Saved")
    XCTAssertEqual(withNote.rectangularTitle, "Send insurance papers before Friday.")
    XCTAssertNil(withNote.rectangularDetail)
    XCTAssertEqual(withNote.savedNote, note)
    XCTAssertTrue(withNote.showsSavedBadge)
    XCTAssertTrue(withNote.isSensitive)

    let withoutNote = VoiceNoteLockScreen.presentation(for: .saved(.now), notes: [])
    XCTAssertEqual(withoutNote.action, .record)
    XCTAssertEqual(withoutNote.rectangularTitle, "Saved")
    XCTAssertEqual(withoutNote.rectangularDetail, VoiceNoteLockScreen.emptyPrompt)
    XCTAssertNil(withoutNote.savedNote)
    XCTAssertTrue(withoutNote.showsSavedBadge)
    XCTAssertTrue(withoutNote.isSensitive)
  }

  func testFailedAndUnsavedMapToRecordAndRedactMessages() {
    let retryable = VoiceNoteLockScreen.presentation(
      for: .failed(.now, "Microphone is busy right now.", canRetry: true),
      notes: []
    )
    XCTAssertEqual(retryable.action, .record)
    XCTAssertEqual(retryable.circularSymbol, "arrow.clockwise")
    XCTAssertEqual(retryable.circularWord, "Retry")
    XCTAssertEqual(retryable.rectangularTitle, "Try again")
    XCTAssertEqual(retryable.rectangularDetail, "Microphone is busy right now.")
    XCTAssertTrue(retryable.isSensitive)

    let blankError = VoiceNoteLockScreen.presentation(
      for: .failed(.now, "\n  ", canRetry: false),
      notes: []
    )
    XCTAssertEqual(blankError.action, .record)
    XCTAssertEqual(blankError.circularSymbol, "mic.fill")
    XCTAssertEqual(blankError.circularWord, "Record")
    XCTAssertEqual(blankError.rectangularTitle, "Could not save")
    XCTAssertEqual(blankError.rectangularDetail, VoiceNoteLockScreen.emptyPrompt)
    XCTAssertTrue(blankError.isSensitive)

    let unsaved = VoiceNoteLockScreen.presentation(for: .unsaved(.now), notes: [])
    XCTAssertEqual(unsaved.action, .record)
    XCTAssertEqual(unsaved.circularSymbol, "doc.on.clipboard")
    XCTAssertEqual(unsaved.rectangularTitle, "Copied note")
    XCTAssertEqual(unsaved.rectangularDetail, "Could not save. Copied to clipboard.")
    XCTAssertTrue(unsaved.isSensitive)
  }

  func testSummarizedTitleCollapsesWhitespaceAndTruncatesLongSingleSentence() {
    XCTAssertNil(VoiceNoteLockScreen.summarizedTitle(" \n\t "))

    let multiline = "  First\n  line\twith   spaces. Second sentence stays out. "
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle(multiline),
      "First line with spaces."
    )

    let longSentence =
      "Remember to bring the spare charger and the adapter cables for the studio monitor"
    let truncated = VoiceNoteLockScreen.summarizedTitle(longSentence, maxLength: 40)
    XCTAssertNotNil(truncated)
    if let truncated {
      XCTAssertLessThanOrEqual(truncated.count, 40)
      XCTAssertTrue(truncated.hasSuffix("..."))
      XCTAssertFalse(truncated.contains("\u{2013}"))
      XCTAssertFalse(truncated.contains("\u{2014}"))
    }

    let unbroken = String(repeating: "a", count: 80)
    let hardCut = VoiceNoteLockScreen.summarizedTitle(unbroken, maxLength: 20)
    XCTAssertEqual(hardCut, String(repeating: "a", count: 17) + "...")
  }

  func testSummarizedTitlePreservesAbbreviationsNumberedListsAndExactWordBoundaries() {
    XCTAssertEqual(VoiceNoteLockScreen.summarizedTitle("Dr. Smith called."), "Dr. Smith called.")
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("Dr. Smith called. Meet at noon."),
      "Dr. Smith called."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("1. Buy milk and eggs."),
      "1. Buy milk and eggs."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("1. Buy milk and eggs. 2. Call Sam."),
      "1. Buy milk and eggs."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("Mr. and Mrs. Lee arrived. See you soon."),
      "Mr. and Mrs. Lee arrived."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("Use e.g. oat milk. Stir well."),
      "Use e.g. oat milk."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("J. K. Smith called. Waiting."),
      "J. K. Smith called."
    )
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("Call me at 5. I need the keys."),
      "Call me at 5."
    )

    // Word-boundary truncation must not count the trailing space against the 3 ellipsis dots.
    XCTAssertEqual(
      VoiceNoteLockScreen.summarizedTitle("Meet the team tomorrow", maxLength: 16),
      "Meet the team..."
    )

    // Short prefix before an unbroken token falls back to character truncation rather than "A...".
    let shortPrefix = "A " + String(repeating: "b", count: 70)
    let summarized = VoiceNoteLockScreen.summarizedTitle(shortPrefix)
    XCTAssertEqual(summarized, "A " + String(repeating: "b", count: 55) + "...")
    XCTAssertEqual(summarized?.count, 60)
  }

  func testPrivacySensitivityCoversSavedFailedAndUnsavedStates() {
    XCTAssertFalse(VoiceNoteLockScreen.presentation(for: .ready, notes: []).isSensitive)

    let note = VoiceNote.Note(id: UUID(), text: "Private reminder.", madeAt: .now)
    XCTAssertTrue(VoiceNoteLockScreen.presentation(for: .ready, notes: [note]).isSensitive)
    XCTAssertTrue(VoiceNoteLockScreen.presentation(for: .saved(.now), notes: [note]).isSensitive)
    XCTAssertTrue(VoiceNoteLockScreen.presentation(for: .saved(.now), notes: []).isSensitive)
    XCTAssertTrue(
      VoiceNoteLockScreen.presentation(for: .failed(.now, "Timed out", canRetry: true), notes: [])
        .isSensitive
    )
    XCTAssertTrue(
      VoiceNoteLockScreen.presentation(for: .failed(.now, "", canRetry: false), notes: [])
        .isSensitive
    )
    XCTAssertTrue(VoiceNoteLockScreen.presentation(for: .unsaved(.now), notes: []).isSensitive)
  }
}
