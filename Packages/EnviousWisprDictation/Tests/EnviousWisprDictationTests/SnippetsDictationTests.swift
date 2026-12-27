import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

/// Scriptable cloud polisher that captures prompts so tests assert zero raw snippet leakage.
private final class CapturingCloudPolisher: TextPolishing {
  private let model: CloudPolishModel?
  private let handler: @Sendable (String, Locale) -> CloudPolishResult
  private let prompts = Mutex<[String]>([])

  var chosenModel: CloudPolishModel? { model }
  var sentPrompts: [String] { prompts.withLock { $0 } }

  init(
    enabled: Bool = true,
    handler: @escaping @Sendable (String, Locale) -> CloudPolishResult = { text, _ in
      CloudPolishResult(text: text, didPolish: true)
    }
  ) {
    self.model = enabled ? CloudPolishModel.choices(for: .claude).first : nil
    self.handler = handler
  }

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    prompts.withLock { $0.append(text) }
    return handler(text, locale)
  }
}

/// Scriptable on-device polisher matching `OnDevicePolishing` for keyboard and app sessions.
private final class CapturingOnDevicePolisher: OnDevicePolishing {
  @MainActor var isChosen: Bool
  private let handler: @Sendable (String, Locale) -> CloudPolishResult
  private let prompts = Mutex<[String]>([])

  var sentPrompts: [String] { prompts.withLock { $0 } }

  @MainActor init(
    isChosen: Bool = true,
    handler: @escaping @Sendable (String, Locale) -> CloudPolishResult = { text, _ in
      CloudPolishResult(text: text, didPolish: true)
    }
  ) {
    self.isChosen = isChosen
    self.handler = handler
  }

  func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    prompts.withLock { $0.append(text) }
    return handler(text, locale)
  }
}

@Suite("Snippets Dictation Pipeline Matrix")
@MainActor final class SnippetsDictationTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

  private let email = Snippet(trigger: "my email", expansion: "alex.rivera@example.com")
  private let signature = Snippet(trigger: "my signature", expansion: "Thanks,\nAlex Rivera")
  private let officeAddress = Snippet(
    trigger: "office address", expansion: "420 Pine Street, Suite 3B.")
  private let statusStamp = Snippet(
    trigger: "status stamp", expansion: "Logged {{date}} at {{time}}")

  private var vocabulary: SnippetVocabulary {
    SnippetVocabulary(
      snippets: [email, signature, officeAddress, statusStamp],
      keyword: "backslash"
    )
  }

  private let frozenClock = SnippetDynamicValues(
    now: Date(timeIntervalSinceReferenceDate: 819_988_200),
    locale: Locale(identifier: "en_US"),
    timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
  )

  private var expectedStamp: String {
    SnippetPlaceholder.resolve(statusStamp.expansion, using: frozenClock)
  }

  isolated deinit { try? FileManager.default.removeItem(at: folder) }

  private enum PolishMode {
    case off
    case onDevice(@Sendable (String, Locale) -> CloudPolishResult)
    case cloud(@Sendable (String, Locale) -> CloudPolishResult)
  }

  private struct RunOutput {
    let text: String
    let usedSnippets: Bool
    let prompts: [String]
    let problem: PolishProblem?
    let record: DictationRecord?
  }

  private func runSession(
    heard: String,
    locale: String = "en_US",
    owner: DictationActorKind = .keyboard,
    cleanupOn: Bool = true,
    deliverImmediately: Bool = true,
    mode: PolishMode = .off
  ) async throws -> RunOutput {
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let journal = DictationJournal(store: store, owner: owner)
    let mic = FakeMicrophone()
    let speech = FakeSpeech(.success(heard))
    let vocab = vocabulary
    let clock = frozenClock
    let cleanup = SpeechCleanup(
      ownWords: { [] },
      isOn: { cleanupOn },
      snippets: { vocab },
      now: { clock }
    )

    let cloudPolisher: CapturingCloudPolisher?
    let onDevicePolisher: CapturingOnDevicePolisher?
    switch mode {
    case .off:
      cloudPolisher = nil
      onDevicePolisher = nil
    case .onDevice(let handler):
      cloudPolisher = nil
      onDevicePolisher = CapturingOnDevicePolisher(handler: handler)
    case .cloud(let handler):
      cloudPolisher = CapturingCloudPolisher(handler: handler)
      onDevicePolisher = nil
    }

    let session = DictationSession(
      microphone: mic,
      speech: speech,
      cleanup: cleanup,
      polisher: cloudPolisher,
      onDevice: onDevicePolisher,
      journal: journal
    )

    var delivered: [(String, Bool)] = []
    session.deliver = { text, usedSnippets in
      guard deliverImmediately else { return false }
      delivered.append((text, usedSnippets))
      return true
    }

    session.start(locale: Locale(identifier: locale))
    mic.speak()
    session.finish()
    mic.send(.stopped)
    #expect(await eventually { session.phase == .idle })

    var problem = session.polishProblem
    if !deliverImmediately {
      session.insertWaitingText { text, usedSnippets in
        delivered.append((text, usedSnippets))
      }
      problem = session.polishProblem
    }
    let output = try #require(delivered.first)
    let prompts = (cloudPolisher?.sentPrompts ?? []) + (onDevicePolisher?.sentPrompts ?? [])
    for prompt in prompts {
      #expect(!prompt.contains("alex.rivera@example.com"))
      #expect(!prompt.contains("Alex Rivera"))
      #expect(!prompt.contains("420 Pine Street"))
      #expect(!prompt.contains(expectedStamp))
    }
    let latestRecord = try store.records().first
    return RunOutput(
      text: output.0,
      usedSnippets: output.1,
      prompts: prompts,
      problem: problem,
      record: latestRecord
    )
  }

  // MARK: - Matrix Cases 1–5 & 7–9 across Keyboard/App & Polish Modes

  @Test("Cases 1a, 1b, 2b, 5b, 7a skip both Cloud and EG-1 across Keyboard and App")
  func snippetOnlyTakesNeverHitPolish() async throws {
    let cases: [(String, String)] = [
      ("Backslash my email.", "alex.rivera@example.com"),
      ("Backslash my signature.", "Thanks,\nAlex Rivera"),
      ("Backslash my email backslash my signature", "alex.rivera@example.com Thanks,\nAlex Rivera"),
      ("Backslash status stamp.", expectedStamp),
    ]
    for owner in [DictationActorKind.keyboard, .app] {
      for (heard, expected) in cases {
        for mode in [PolishMode.off, .onDevice({ t, _ in .init(text: t, didPolish: true) }), .cloud({ t, _ in .init(text: t, didPolish: true) })] {
          let run = try await runSession(heard: heard, owner: owner, mode: mode)
          #expect(run.text == expected)
          #expect(run.usedSnippets == true)
          #expect(run.prompts.isEmpty)
        }
      }
    }
  }

  @Test("Cases 2a, 2b, 3, 4a, 4b, 5a, 7b expand cleanly with polish off, EG-1, and Cloud BYOK")
  func mixedSentencePositionsAndPlaceholders() async throws {
    let echo: @Sendable (String, Locale) -> CloudPolishResult = { text, _ in
      CloudPolishResult(text: text, didPolish: true)
    }
    let cases: [(String, String)] = [
      (
        "Backslash my email is where you can send the draft invoices.",
        "alex.rivera@example.com is where you can send the draft invoices."
      ),
      (
        "Backslash office address. Call Maya when you arrive.",
        "420 Pine Street, Suite 3B. Call Maya when you arrive."
      ),
      (
        "Um, please send the draft contract to backslash my email before five pm today.",
        "Please send the draft contract to alex.rivera@example.com before 5:00 PM today."
      ),
      (
        "Please send the signed copy to backslash my email.",
        "Please send the signed copy to alex.rivera@example.com."
      ),
      (
        "Everything looks ready for Monday. Backslash my signature.",
        "Everything looks ready for Monday. Thanks,\nAlex Rivera."
      ),
      (
        "Send the invoice to backslash my email and close with backslash my signature.",
        "Send the invoice to alex.rivera@example.com and close with Thanks,\nAlex Rivera."
      ),
      (
        "Update for the Riverdale checklist, backslash status stamp, please confirm.",
        "Update for the Riverdale checklist, \(expectedStamp), please confirm."
      ),
    ]
    for (heard, expected) in cases {
      for owner in [DictationActorKind.keyboard, .app] {
        for mode in [PolishMode.off, .onDevice(echo), .cloud(echo)] {
          let run = try await runSession(heard: heard, owner: owner, mode: mode)
          #expect(run.text == expected)
          #expect(run.usedSnippets == true)
          switch mode {
          case .off: #expect(run.prompts.isEmpty)
          case .onDevice, .cloud: #expect(run.prompts.count == 1)
          }
        }
      }
    }
  }

  // MARK: - Case 6 (SpokenTakeBack + Sentinel Invariant)

  @Test("Case 6a/6b/6c/6e and Case 6d strict rejection under SpokenTakeBack and Sentinel Invariant")
  func takeBackAndSentinelGuards() async throws {
    // 6a: Correction before snippet -> keeps kept snippet.
    let heard6a = "Email the invoice to Sam at the office, never mind, send it to backslash my email."
    let off6a = try await runSession(heard: heard6a, mode: .off)
    #expect(off6a.text == "Email the invoice to Sam at the office, never mind, send it to alex.rivera@example.com.")
    #expect(off6a.usedSnippets == true)

    let cutAfterNeverMind: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      guard let range = masked.range(of: "never mind, ") else {
        return CloudPolishResult(text: masked, didPolish: true)
      }
      var kept = String(masked[range.upperBound...])
      if let first = kept.first {
        kept = first.uppercased() + kept.dropFirst()
      }
      return CloudPolishResult(text: kept, didPolish: true)
    }
    for owner in [DictationActorKind.keyboard, .app] {
      for mode in [PolishMode.onDevice(cutAfterNeverMind), .cloud(cutAfterNeverMind)] {
        let on6a = try await runSession(heard: heard6a, owner: owner, mode: mode)
        #expect(on6a.text == "Send it to alex.rivera@example.com.")
        #expect(on6a.usedSnippets == true)
      }
    }

    // 6b: Snippet before "never mind" (taking back the snippet itself) -> accepts omission cleanly & clears usedSnippets.
    let heard6b = "Send it to backslash my email, never mind, call Maya instead."
    let off6b = try await runSession(heard: heard6b, mode: .off)
    #expect(off6b.text == "Send it to alex.rivera@example.com, never mind, call Maya instead.")
    #expect(off6b.usedSnippets == true)
    for owner in [DictationActorKind.keyboard, .app] {
      for mode in [PolishMode.onDevice(cutAfterNeverMind), .cloud(cutAfterNeverMind)] {
        let on6b = try await runSession(heard: heard6b, owner: owner, mode: mode)
        #expect(on6b.text == "Call Maya instead.")
        #expect(on6b.usedSnippets == false)
      }
    }

    // 6c: Snippet in sentence 1, "never mind" in sentence 2.
    let heard6c = "Send the invoice to backslash my email. Meet on Monday, never mind, meet on Tuesday."
    let edit6c: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      CloudPolishResult(
        text: masked.replacingOccurrences(of: "Meet on Monday, never mind, meet on Tuesday.", with: "Meet on Tuesday."),
        didPolish: true
      )
    }
    let on6c = try await runSession(heard: heard6c, mode: .cloud(edit6c))
    #expect(on6c.text == "Send the invoice to alex.rivera@example.com. Meet on Tuesday.")
    #expect(on6c.usedSnippets == true)

    // 6e: Two snippets, first taken back, second kept -> accepts omission + expands second.
    let heard6e = "Send it to backslash my email, never mind, send it to backslash my signature."
    let on6e = try await runSession(heard: heard6e, mode: .onDevice(cutAfterNeverMind))
    #expect(on6e.text == "Send it to Thanks,\nAlex Rivera.")
    #expect(on6e.usedSnippets == true)

    // 6d: Missing sentinel WITHOUT take-back, doubled sentinel, and reordered sentinels all reject & fall back.
    let heard5a = "Send the invoice to backslash my email and close with backslash my signature."
    let dropWithoutCue: @Sendable (String, Locale) -> CloudPolishResult = { _, _ in
      CloudPolishResult(text: "Send the invoice and close.", didPolish: true)
    }
    let doubleFirst: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      let parts = masked.components(separatedBy: "EWSNIP")
      guard parts.count >= 3 else { return CloudPolishResult(text: masked, didPolish: true) }
      let s1 = "EWSNIP" + String(parts[1].prefix(32))
      let s2 = "EWSNIP" + String(parts[2].prefix(32))
      return CloudPolishResult(text: "Send to \(s1) and \(s1) close \(s2).", didPolish: true)
    }
    let swapBoth: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      let parts = masked.components(separatedBy: "EWSNIP")
      guard parts.count >= 3 else { return CloudPolishResult(text: masked, didPolish: true) }
      let s1 = "EWSNIP" + String(parts[1].prefix(32))
      let s2 = "EWSNIP" + String(parts[2].prefix(32))
      return CloudPolishResult(text: "Send to \(s2) and close with \(s1).", didPolish: true)
    }
    for bad in [dropWithoutCue, doubleFirst, swapBoth] {
      let run = try await runSession(heard: heard5a, mode: .cloud(bad))
      #expect(
        run.text
          == "Send the invoice to alex.rivera@example.com and close with Thanks,\nAlex Rivera.")
      #expect(run.usedSnippets == true)
    }
  }

  // MARK: - Case 8 (Japanese & Thai) & Case 9 (False Positives)

  @Test("Cases 8a–8d: Japanese and Thai expansion, length threshold exclusion, and unspaced boundary")
  func japaneseAndThaiBehavior() async throws {
    let echo: @Sendable (String, Locale) -> CloudPolishResult = { t, _ in
      CloudPolishResult(text: t, didPolish: true)
    }

    // 8a: Long spaced Japanese -> hits polish with sentinel masked.
    let jaLong = try await runSession(
      heard: "明日の会議の資料は backslash my email まで送ってください。",
      locale: "ja_JP",
      mode: .cloud(echo)
    )
    #expect(jaLong.text == "明日の会議の資料は alex.rivera@example.com まで送ってください。")
    #expect(jaLong.prompts.count == 1)
    #expect(jaLong.usedSnippets == true)

    // 8b: Short spaced Japanese -> 3 chars without sentinel (< 10), skips polish cleanly!
    let jaShort = try await runSession(
      heard: "送って backslash my email",
      locale: "ja_JP",
      mode: .cloud(echo)
    )
    #expect(jaShort.text == "送って alex.rivera@example.com")
    #expect(jaShort.prompts.isEmpty)
    #expect(jaShort.usedSnippets == true)

    // 8c: Spaced Thai -> hits polish cleanly with masked sentinel.
    let thLong = try await runSession(
      heard: "กรุณาส่งเอกสารฉบับร่างมาที่ backslash my email ภายในวันพรุ่งนี้นะครับ",
      locale: "th_TH",
      mode: .cloud(echo)
    )
    #expect(thLong.text == "กรุณาส่งเอกสารฉบับร่างมาที่ alex.rivera@example.com ภายในวันพรุ่งนี้นะครับ")
    #expect(thLong.prompts.count == 1)
    #expect(thLong.usedSnippets == true)

    // 8d: Unspaced CJK / Thai around keyword -> stays literal (whitespace tokenizer parity).
    let unspacedJa = try await runSession(
      heard: "資料はbackslash my emailまで", locale: "ja_JP", mode: .off)
    #expect(unspacedJa.text == "資料はbackslash my emailまで")
    #expect(unspacedJa.usedSnippets == false)

    let unspacedTh = try await runSession(
      heard: "ส่งที่backslash my emailนะ", locale: "th_TH", mode: .off)
    #expect(unspacedTh.text == "ส่งที่backslash my emailนะ")
    #expect(unspacedTh.usedSnippets == false)
  }

  @Test("Cases 9a–9f: words that sound like a snippet or keyword never expand")
  func nearMissesNeverExpand() async throws {
    let inputs = [
      "Please check my email before the afternoon meeting.",
      "Send the draft to back slash my email today.",
      "Type a backslash before my folder name in the path.",
      "Use a backslash. My email is ready for review.",
      "Type backslash my. Email the invoice to Pat.",
      "Use backslash email or backslash my emails here.",
    ]
    for heard in inputs {
      let run = try await runSession(heard: heard, mode: .off)
      #expect(run.text == heard)
      #expect(run.usedSnippets == false)
    }
  }

  // MARK: - Journal Draft Recovery, Cleanup-Off, App->Keyboard Handoff, PastDictations

  @Test("Draft saved mid-polish never writes raw EWSNIP sentinel and survives cleanup-off fallback")
  func midPolishDraftAndCleanupOffFallback() async throws {
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let journal = DictationJournal(store: store, owner: .keyboard)
    let mic = FakeMicrophone()
    let polisher = FakePolisher()
    let vocab = vocabulary
    let cleanup = SpeechCleanup(
      ownWords: { [] },
      isOn: { false },
      snippets: { vocab },
      now: { self.frozenClock }
    )
    let session = DictationSession(
      microphone: mic,
      speech: FakeSpeech(.success("Um, please send this draft to backslash my email.")),
      cleanup: cleanup,
      polisher: polisher,
      journal: journal
    )
    var delivered: [(String, Bool)] = []
    session.deliver = { text, used in
      delivered.append((text, used))
      return true
    }

    session.start(locale: Locale(identifier: "en_US"))
    mic.speak()
    session.finish()
    mic.send(.stopped)
    #expect(await eventually { session.phase == .polishing })

    // Keyboard closed mid-polish -> recovered draft must already hold expanded text and usedSnippets.
    await journal.settled()
    let draft = try #require(try store.records().first)
    #expect(draft.finalText == "Um, please send this draft to alex.rivera@example.com.")
    #expect(draft.finalText?.contains("EWSNIP") == false)
    #expect(draft.usedSnippets == true)

    // Timed-out / failed polish falls back cleanly preserving cleanup-off phrasing + expansion.
    polisher.fail(.timedOut, keeping: polisher.texts[0])
    #expect(await eventually { session.phase == .idle })
    #expect(delivered.first?.0 == "Um, please send this draft to alex.rivera@example.com.")
    #expect(delivered.first?.1 == true)
  }

  @Test("App-to-keyboard recovery preserves usedSnippets across insertAppWords and PastDictations honors snippets")
  func crossProcessHandoffAndPastDictations() async throws {
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let appJournal = DictationJournal(store: store, owner: .app)
    let vocab = vocabulary
    let clock = frozenClock
    let cleanup = SpeechCleanup(snippets: { vocab }, now: { clock })
    let appMic = FakeMicrophone()
    let appSession = DictationSession(
      microphone: appMic,
      speech: FakeSpeech(.success("Backslash my email.")),
      cleanup: cleanup,
      polisher: CapturingCloudPolisher(),
      journal: appJournal
    )
    appSession.deliver = { _, _ in false }
    appSession.start(locale: Locale(identifier: "en_US"))
    appMic.speak()
    appSession.finish()
    appMic.send(.stopped)
    #expect(await eventually { appSession.phase == .idle })

    // Keyboard recovers app words and receives usedSnippets == true.
    let kbJournal = DictationJournal(store: store, owner: .keyboard)
    let kbSession = DictationSession(
      microphone: FakeMicrophone(), speech: FakeSpeech([]), cleanup: cleanup, journal: kbJournal)
    await kbSession.recover()
    let appWords = try #require(kbSession.appWords)
    var typed: [(String, Bool)] = []
    #expect(kbSession.insertAppWords(appWords) { text, used in typed.append((text, used)) })
    #expect(typed.first?.0 == "alex.rivera@example.com")
    #expect(typed.first?.1 == true)

    // PastDictations writeAgain skips polish for whole-snippet and masks mixed dictations.
    let claimMixed = try store.begin(owner: DictationOwner(kind: .app), language: "en_US")
    try store.finishCapture(claim: claimMixed)
    try store.finishDelivery(
      claim: claimMixed,
      raw: "Um, send this invoice to backslash my email tomorrow morning.",
      final: "Old text",
      usedSnippets: true
    )

    let cloud = CapturingCloudPolisher { masked, _ in
      CloudPolishResult(
        text: masked.replacingOccurrences(of: "Send this", with: "Please send this"),
        didPolish: true)
    }
    let history = DictationHistory(store: store)
    let past = PastDictations(
      history: history,
      speech: FakeSpeech([]),
      cleanup: cleanup,
      polisher: cloud
    )
    await past.refresh()
    let items = try #require(past.all)
    let mixedItem = try #require(items.first { $0.id == claimMixed.recordID })
    let err = await past.writeAgain(mixedItem)
    #expect(err == nil)
    #expect(cloud.sentPrompts.count == 1)
    #expect(cloud.sentPrompts[0].contains("EWSNIP"))
    #expect(!cloud.sentPrompts[0].contains("alex.rivera@example.com"))
    let updated = try #require(past.all?.first { $0.id == claimMixed.recordID })
    #expect(updated.displayText.contains("alex.rivera@example.com"))
    #expect(!updated.displayText.contains("EWSNIP"))

    // Lowercased/corrupted sentinel from polish in PastDictations.writeAgain rejects and keeps saved text.
    let mutatingCloud = CapturingCloudPolisher { masked, _ in
      CloudPolishResult(text: masked.lowercased(), didPolish: true)
    }
    let mutatingPast = PastDictations(
      history: history, speech: FakeSpeech([]), cleanup: cleanup, polisher: mutatingCloud)
    await mutatingPast.refresh()
    let currentItem = try #require(mutatingPast.all?.first { $0.id == claimMixed.recordID })
    let rejectErr = await mutatingPast.writeAgain(currentItem)
    #expect(rejectErr == .polish(PolishProblem(provider: .claude, reason: .outputRejected)))
    #expect(mutatingPast.all?.first { $0.id == claimMixed.recordID }?.displayText == updated.displayText)

    // tryAgain on a failed recording uses snippets and sets usedSnippets on delivered record.
    let failedClaim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.appendAudio(Data(count: 64_000), claim: failedClaim)
    try store.finishCapture(claim: failedClaim)
    try store.fail(reason: "transcriptionFailed", claim: failedClaim)
    let retryPast = PastDictations(
      history: history,
      speech: FakeSpeech(.success("Backslash my signature.")),
      cleanup: cleanup,
      polisher: CapturingCloudPolisher(enabled: false)
    )
    await retryPast.refresh()
    let retryItem = try #require(retryPast.all?.first { $0.id == failedClaim.recordID })
    #expect(await retryPast.tryAgain(retryItem) == nil)
    #expect(try store.record(id: failedClaim.recordID)?.finalText == "Thanks,\nAlex Rivera")
    #expect(try store.record(id: failedClaim.recordID)?.usedSnippets == true)
  }
}
