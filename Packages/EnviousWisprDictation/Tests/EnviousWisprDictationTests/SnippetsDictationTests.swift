import EnviousWisprCore
import Foundation
import Observation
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

/// Observable gate flipped once on-device polish has actually been entered.
@Observable @MainActor private final class EG1EntryGate {
  var didEnter = false
}

/// On-device stub capturing the exact disk draft at entry before suspending on an answer stream.
private final class SuspendingKeyboardEG1: OnDevicePolishing {
  @MainActor var isChosen: Bool { true }
  private let store: DictationStore
  private let gate: EG1EntryGate
  private let entry = Mutex<(prompt: String, draft: DictationRecord?)?>(nil)
  private let answers = AsyncStream.makeStream(of: CloudPolishResult.self)

  init(store: DictationStore, gate: EG1EntryGate) {
    self.store = store
    self.gate = gate
  }

  var captured: (prompt: String, draft: DictationRecord?)? { entry.withLock { $0 } }

  func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    // Capture disk state at the instant EG-1 starts, before awaiting anything.
    let draftAtEntry = try? store.records().first
    entry.withLock { $0 = (text, draftAtEntry) }
    var iterator = answers.stream.makeAsyncIterator()
    Task { @MainActor [gate] in gate.didEnter = true }
    return await iterator.next()
      ?? CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
  }

  func resume(_ result: CloudPolishResult) {
    answers.continuation.yield(result)
  }

  func finish() {
    answers.continuation.finish()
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
  private let riverdaleTeam = Snippet(
    trigger: "riverdale team", expansion: "The Riverdale Team")

  private var vocabulary: SnippetVocabulary {
    SnippetVocabulary(
      snippets: [email, signature, officeAddress, statusStamp, riverdaleTeam],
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
    let snippets: SnippetPresence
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

    var delivered: [(String, SnippetPresence)] = []
    session.deliver = { text, snippets in
      guard deliverImmediately else { return false }
      delivered.append((text, snippets))
      return true
    }

    session.start(locale: Locale(identifier: locale))
    mic.speak()
    session.finish()
    mic.send(.stopped)
    #expect(await eventually { session.phase == .idle })

    var problem = session.polishProblem
    if !deliverImmediately {
      session.insertWaitingText { text, snippets in
        delivered.append((text, snippets))
      }
      problem = session.polishProblem
    }
    let output = try #require(delivered.first)
    let prompts = (cloudPolisher?.sentPrompts ?? []) + (onDevicePolisher?.sentPrompts ?? [])
    for prompt in prompts {
      #expect(!prompt.contains("alex.rivera@example.com"))
      #expect(!prompt.contains("Alex Rivera"))
      #expect(!prompt.contains("420 Pine Street"))
      #expect(!prompt.contains("The Riverdale Team"))
      #expect(!prompt.contains(expectedStamp))
    }
    let latestRecord = try store.records().first
    return RunOutput(
      text: output.0,
      snippets: output.1,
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
        for mode in [
          PolishMode.off, .onDevice({ t, _ in .init(text: t, didPolish: true) }),
          .cloud({ t, _ in .init(text: t, didPolish: true) }),
        ] {
          let run = try await runSession(heard: heard, owner: owner, mode: mode)
          #expect(run.text == expected)
          #expect(run.snippets == SnippetPresence(any: true, atStart: true, atEnd: true))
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
    let cases: [(String, String, SnippetPresence)] = [
      (
        "Backslash my email is where you can send the draft invoices.",
        "alex.rivera@example.com is where you can send the draft invoices.",
        SnippetPresence(any: true, atStart: true, atEnd: false)
      ),
      (
        "Backslash office address. Call Maya when you arrive.",
        "420 Pine Street, Suite 3B. Call Maya when you arrive.",
        SnippetPresence(any: true, atStart: true, atEnd: false)
      ),
      (
        "Um, please send the draft contract to backslash my email before five pm today.",
        "Please send the draft contract to alex.rivera@example.com before 5:00 PM today.",
        SnippetPresence(any: true, atStart: false, atEnd: false)
      ),
      (
        "Please send the signed copy to backslash my email.",
        "Please send the signed copy to alex.rivera@example.com.",
        SnippetPresence(any: true, atStart: false, atEnd: false)
      ),
      (
        "Everything looks ready for Monday. Backslash my signature.",
        "Everything looks ready for Monday. Thanks,\nAlex Rivera.",
        SnippetPresence(any: true, atStart: false, atEnd: false)
      ),
      (
        "Meet the Riverdale team tomorrow at backslash office address.",
        "Meet the Riverdale team tomorrow at 420 Pine Street, Suite 3B.",
        SnippetPresence(any: true, atStart: false, atEnd: true)
      ),
      (
        "Send the invoice to backslash my email and close with backslash my signature.",
        "Send the invoice to alex.rivera@example.com and close with Thanks,\nAlex Rivera.",
        SnippetPresence(any: true, atStart: false, atEnd: false)
      ),
      (
        "Update for the Riverdale checklist, backslash status stamp, please confirm.",
        "Update for the Riverdale checklist, \(expectedStamp), please confirm.",
        SnippetPresence(any: true, atStart: false, atEnd: false)
      ),
    ]
    for (heard, expected, expectedPresence) in cases {
      for owner in [DictationActorKind.keyboard, .app] {
        for mode in [PolishMode.off, .onDevice(echo), .cloud(echo)] {
          let run = try await runSession(heard: heard, owner: owner, mode: mode)
          #expect(run.text == expected)
          #expect(run.snippets == expectedPresence)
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
    let heard6a =
      "Email the invoice to Sam at the office, never mind, send it to backslash my email."
    let off6a = try await runSession(heard: heard6a, mode: .off)
    #expect(
      off6a.text
        == "Email the invoice to Sam at the office, never mind, send it to alex.rivera@example.com."
    )
    #expect(off6a.snippets.any)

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
        #expect(on6a.snippets.any)
      }
    }

    // 6b: Snippet before "never mind" (taking back the snippet itself) -> clears SnippetPresence.
    let heard6b = "Send it to backslash my email, never mind, call Maya instead."
    let off6b = try await runSession(heard: heard6b, mode: .off)
    #expect(off6b.text == "Send it to alex.rivera@example.com, never mind, call Maya instead.")
    #expect(off6b.snippets.any)
    for owner in [DictationActorKind.keyboard, .app] {
      for mode in [PolishMode.onDevice(cutAfterNeverMind), .cloud(cutAfterNeverMind)] {
        let on6b = try await runSession(heard: heard6b, owner: owner, mode: mode)
        #expect(on6b.text == "Call Maya instead.")
        #expect(on6b.snippets == .none)
      }
    }

    // 6c: Snippet in sentence 1, "never mind" in sentence 2.
    let heard6c =
      "Send the invoice to backslash my email. Meet on Monday, never mind, meet on Tuesday."
    let edit6c: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      CloudPolishResult(
        text: masked.replacingOccurrences(
          of: "Meet on Monday, never mind, meet on Tuesday.", with: "Meet on Tuesday."),
        didPolish: true
      )
    }
    let on6c = try await runSession(heard: heard6c, mode: .cloud(edit6c))
    #expect(on6c.text == "Send the invoice to alex.rivera@example.com. Meet on Tuesday.")
    #expect(on6c.snippets.any)

    // 6e: Two snippets, first taken back, second kept -> accepts omission + expands second.
    let heard6e = "Send it to backslash my email, never mind, send it to backslash my signature."
    let on6e = try await runSession(heard: heard6e, mode: .onDevice(cutAfterNeverMind))
    #expect(on6e.text == "Send it to Thanks,\nAlex Rivera.")
    #expect(on6e.snippets.any)

    // 6d: Missing sentinel WITHOUT take-back, doubled sentinel, and reordered sentinels all reject & fall back.
    let heard5a = "Send the invoice to backslash my email and close with backslash my signature."
    let dropWithoutCue: @Sendable (String, Locale) -> CloudPolishResult = { _, _ in
      CloudPolishResult(text: "Send the invoice and close.", didPolish: true)
    }
    let doubleFirst: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      let parts = masked.components(separatedBy: "EWSNIP")
      guard parts.count >= 3 else { return CloudPolishResult(text: masked, didPolish: true) }
      let s1 = "EWSNIP" + String(parts[1].prefix(32))  // counted: at least three, above
      let s2 = "EWSNIP" + String(parts[2].prefix(32))  // counted: at least three, above
      return CloudPolishResult(text: "Send to \(s1) and \(s1) close \(s2).", didPolish: true)
    }
    let swapBoth: @Sendable (String, Locale) -> CloudPolishResult = { masked, _ in
      let parts = masked.components(separatedBy: "EWSNIP")
      guard parts.count >= 3 else { return CloudPolishResult(text: masked, didPolish: true) }
      let s1 = "EWSNIP" + String(parts[1].prefix(32))  // counted: at least three, above
      let s2 = "EWSNIP" + String(parts[2].prefix(32))  // counted: at least three, above
      return CloudPolishResult(text: "Send to \(s2) and close with \(s1).", didPolish: true)
    }
    for bad in [dropWithoutCue, doubleFirst, swapBoth] {
      let run = try await runSession(heard: heard5a, mode: .cloud(bad))
      #expect(
        run.text
          == "Send the invoice to alex.rivera@example.com and close with Thanks,\nAlex Rivera.")
      #expect(run.snippets.any)
    }
  }

  // MARK: - Case 8 (Japanese & Thai), Case 9 (False Positives), & PR 216 CursorJoint Matrix

  @Test(
    "Cases 8a–8d: Japanese and Thai expansion, length threshold exclusion, and unspaced boundary")
  func japaneseAndThaiBehavior() async throws {
    let echo: @Sendable (String, Locale) -> CloudPolishResult = { t, _ in
      CloudPolishResult(text: t, didPolish: true)
    }

    let jaLong = try await runSession(
      heard: "明日の会議の資料は backslash my email まで送ってください。",
      locale: "ja_JP",
      mode: .cloud(echo)
    )
    #expect(jaLong.text == "明日の会議の資料は alex.rivera@example.com まで送ってください。")
    #expect(jaLong.prompts.count == 1)
    #expect(jaLong.snippets.any)

    let jaShort = try await runSession(
      heard: "送って backslash my email",
      locale: "ja_JP",
      mode: .cloud(echo)
    )
    #expect(jaShort.text == "送って alex.rivera@example.com")
    #expect(jaShort.prompts.isEmpty)
    #expect(jaShort.snippets.any)

    let thLong = try await runSession(
      heard: "กรุณาส่งเอกสารฉบับร่างมาที่ backslash my email ภายในวันพรุ่งนี้นะครับ",
      locale: "th_TH",
      mode: .cloud(echo)
    )
    #expect(thLong.text == "กรุณาส่งเอกสารฉบับร่างมาที่ alex.rivera@example.com ภายในวันพรุ่งนี้นะครับ")
    #expect(thLong.prompts.count == 1)
    #expect(thLong.snippets.any)

    let unspacedJa = try await runSession(
      heard: "資料はbackslash my emailまで", locale: "ja_JP", mode: .off)
    #expect(unspacedJa.text == "資料はbackslash my emailまで")
    #expect(unspacedJa.snippets == .none)

    let unspacedTh = try await runSession(
      heard: "ส่งที่backslash my emailนะ", locale: "th_TH", mode: .off)
    #expect(unspacedTh.text == "ส่งที่backslash my emailนะ")
    #expect(unspacedTh.snippets == .none)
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
      #expect(run.snippets == .none)
    }
  }

  @Test(
    "PR 216 CursorJoint leaves snippet capitals, first words, and trailing full stops untouched")
  func cursorJointMatrixPreservation() async throws {
    // 1. "I will bring " then a snippet starting with a capital.
    let bring = try await runSession(heard: "Backslash my signature.")
    #expect(bring.snippets.atStart == true)
    #expect(
      CursorJoint.text(
        bring.text, before: "I will bring ", after: "", spellings: [], language: "en",
        keepStart: bring.snippets.atStart, keepEnd: bring.snippets.atEnd) == "Thanks,\nAlex Rivera")
    #expect(
      CursorJoint.text(
        "Milk and bread", before: "I will bring ", after: "", spellings: [], language: "en",
        keepStart: true, keepEnd: false) == "Milk and bread")
    #expect(
      CursorJoint.text(
        "Milk and bread", before: "I will bring ", after: "", spellings: [], language: "en",
        keepStart: false, keepEnd: false) == "milk and bread")

    // 2. "send it to the " then a snippet starting with "The".
    let sendThe = try await runSession(heard: "Backslash riverdale team.")
    #expect(sendThe.snippets.atStart == true)
    #expect(
      CursorJoint.text(
        sendThe.text, before: "send it to the ", after: "", spellings: [], language: "en",
        keepStart: sendThe.snippets.atStart, keepEnd: sendThe.snippets.atEnd)
        == "The Riverdale Team")

    // 3. A snippet ending in a full stop in front of an existing one.
    let stopBeforeStop = try await runSession(heard: "Meet at backslash office address.")
    #expect(stopBeforeStop.snippets == SnippetPresence(any: true, atStart: false, atEnd: true))
    #expect(
      CursorJoint.text(
        stopBeforeStop.text, before: "We should ", after: ".", spellings: [], language: "en",
        keepStart: stopBeforeStop.snippets.atStart, keepEnd: stopBeforeStop.snippets.atEnd)
        == "meet at 420 Pine Street, Suite 3B.")

    // 4. Snippet at start + prose at end keeps snippet capital and trims touching duplicate period.
    let startThenProse = try await runSession(heard: "Backslash riverdale team is ready.")
    #expect(startThenProse.snippets == SnippetPresence(any: true, atStart: true, atEnd: false))
    #expect(
      CursorJoint.text(
        startThenProse.text, before: "send it to the ", after: ".", spellings: [], language: "en",
        keepStart: startThenProse.snippets.atStart, keepEnd: startThenProse.snippets.atEnd)
        == "The Riverdale Team is ready")

    // 5. Ordinary non-snippet dictation still applies CursorJoint normally.
    let plain = try await runSession(heard: "The blue folder.")
    #expect(plain.snippets == .none)
    #expect(
      CursorJoint.text(
        plain.text, before: "I will bring ", after: ".", spellings: [], language: "en",
        keepStart: plain.snippets.atStart, keepEnd: plain.snippets.atEnd) == "the blue folder")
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
    var delivered: [(String, SnippetPresence)] = []
    session.deliver = { text, snippets in
      delivered.append((text, snippets))
      return true
    }

    session.start(locale: Locale(identifier: "en_US"))
    mic.speak()
    session.finish()
    mic.send(.stopped)
    #expect(await eventually { session.phase == .polishing })

    await journal.settled()
    let draft = try #require(try store.records().first)
    #expect(draft.finalText == "Um, please send this draft to alex.rivera@example.com.")
    #expect(draft.finalText?.contains("EWSNIP") == false)
    #expect(draft.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))

    polisher.fail(.timedOut)
    #expect(await eventually { session.phase == .idle })
    #expect(delivered.first?.0 == "Um, please send this draft to alex.rivera@example.com.")
    #expect(delivered.first?.1 == SnippetPresence(any: true, atStart: false, atEnd: false))
  }

  @Test(
    "App-to-keyboard recovery preserves SnippetPresence across insertAppWords and PastDictations honors snippets"
  )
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

    let kbJournal = DictationJournal(store: store, owner: .keyboard)
    let kbSession = DictationSession(
      microphone: FakeMicrophone(), speech: FakeSpeech([]), cleanup: cleanup, journal: kbJournal)
    await kbSession.recover()
    let appWords = try #require(kbSession.appWords)
    var typed: [(String, SnippetPresence)] = []
    #expect(kbSession.insertAppWords(appWords) { text, snippets in typed.append((text, snippets)) })
    #expect(typed.first?.0 == "alex.rivera@example.com")
    #expect(typed.first?.1 == SnippetPresence(any: true, atStart: true, atEnd: true))

    let claimMixed = try store.begin(owner: DictationOwner(kind: .app), language: "en_US")
    try store.finishCapture(claim: claimMixed)
    try store.finishDelivery(
      claim: claimMixed,
      raw: "Um, send this invoice to backslash my email tomorrow morning.",
      final: "Old text",
      snippets: SnippetPresence(any: true, atStart: false, atEnd: false)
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
    guard case .newVersion(let version) = await past.writeAgain(mixedItem) else {
      Issue.record("Expected preview version from PastDictations.writeAgain")
      return
    }
    #expect(version.current == "Old text")
    #expect(version.new.contains("alex.rivera@example.com"))
    #expect(!version.new.contains("EWSNIP"))
    #expect(version.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))
    #expect(cloud.sentPrompts.count == 1)
    let sent = try #require(cloud.sentPrompts.first)
    #expect(sent.contains("EWSNIP"))
    #expect(!sent.contains("alex.rivera@example.com"))
    #expect(try store.record(id: claimMixed.recordID)?.finalText == "Old text")
    let keepErr = await past.keep(version)
    #expect(keepErr == nil)
    let updated = try #require(past.all?.first { $0.id == claimMixed.recordID })
    #expect(updated.displayText == version.new)
    #expect(try store.record(id: claimMixed.recordID)?.snippets == version.snippets)

    let mutatingCloud = CapturingCloudPolisher { masked, _ in
      CloudPolishResult(text: masked.lowercased(), didPolish: true)
    }
    let mutatingPast = PastDictations(
      history: history, speech: FakeSpeech([]), cleanup: cleanup, polisher: mutatingCloud)
    await mutatingPast.refresh()
    let currentItem = try #require(mutatingPast.all?.first { $0.id == claimMixed.recordID })
    let rejectErr = await mutatingPast.writeAgain(currentItem)
    #expect(
      rejectErr == .problem(.polish(PolishProblem(provider: .claude, reason: .outputRejected))))
    #expect(
      mutatingPast.all?.first { $0.id == claimMixed.recordID }?.displayText == updated.displayText)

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
    #expect(
      try store.record(id: failedClaim.recordID)?.snippets
        == SnippetPresence(any: true, atStart: true, atEnd: true))
  }

  @Test(
    "Keyboard EG-1 receives masked text, resolves snippets on cancellation/rejection, and flushes draft first"
  )
  func keyboardEG1MaskedInputDraftFlushAndSentinelResolution() async throws {
    let mixed = "Please send the signed copy to backslash my email."

    // 1. Silent cancellation (no room / load mark off): EG-1 still sees EWSNIP, delivers unmasked text.
    let cancelled = try await runSession(
      heard: mixed,
      owner: .keyboard,
      mode: .onDevice { masked, _ in
        CloudPolishResult(text: masked, didPolish: false, fallbackReason: .cancelled)
      }
    )
    #expect(cancelled.prompts.count == 1)
    let prompt = try #require(cancelled.prompts.first)
    #expect(prompt.contains("EWSNIP"))
    #expect(!prompt.contains("alex.rivera@example.com"))
    #expect(cancelled.text == "Please send the signed copy to alex.rivera@example.com.")
    #expect(!cancelled.text.contains("EWSNIP"))
    #expect(cancelled.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))
    #expect(cancelled.problem == nil)

    // 2. Dropped sentinel without take-back cue: falls back cleanly without leaking raw sentinel.
    let rejected = try await runSession(
      heard: mixed,
      owner: .keyboard,
      mode: .onDevice { _, _ in
        CloudPolishResult(text: "Please send the signed copy.", didPolish: true)
      }
    )
    #expect(rejected.prompts.count == 1)
    #expect(try #require(rejected.prompts.first).contains("EWSNIP"))
    #expect(rejected.text == "Please send the signed copy to alex.rivera@example.com.")
    #expect(!rejected.text.contains("EWSNIP"))
    #expect(rejected.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))
    #expect(rejected.problem == nil)

    // 3. Failed draft flush blocks loading keyboard EG-1 while still delivering unmasked snippet text.
    let blockedStoreFile = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try Data().write(to: blockedStoreFile)
    defer { try? FileManager.default.removeItem(at: blockedStoreFile) }

    let vocab = vocabulary
    let clock = frozenClock
    let cleanup = SpeechCleanup(
      ownWords: { [] }, isOn: { true }, snippets: { vocab }, now: { clock })

    let blockedMic = FakeMicrophone()
    let blockedEG1 = CapturingOnDevicePolisher()
    let blockedSession = DictationSession(
      microphone: blockedMic,
      speech: FakeSpeech(.success(mixed)),
      cleanup: cleanup,
      polisher: nil,
      onDevice: blockedEG1,
      journal: DictationJournal(store: DictationStore(rootURL: blockedStoreFile), owner: .keyboard)
    )
    var blockedDelivered: [(String, SnippetPresence)] = []
    blockedSession.deliver = { text, snippets in
      blockedDelivered.append((text, snippets))
      return true
    }
    blockedSession.start(locale: Locale(identifier: "en_US"))
    blockedMic.speak()
    blockedSession.finish()
    blockedMic.send(.stopped)
    #expect(await eventually { blockedSession.phase == .idle })
    #expect(blockedEG1.sentPrompts.isEmpty)
    #expect(blockedDelivered.first?.0 == "Please send the signed copy to alex.rivera@example.com.")
    #expect(blockedDelivered.first?.1 == SnippetPresence(any: true, atStart: false, atEnd: false))

    // 4. Draft is flushed with unmasked text and SnippetPresence BEFORE keyboard EG-1 runs.
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let journal = DictationJournal(store: store, owner: .keyboard)
    let mic = FakeMicrophone()
    let gate = EG1EntryGate()
    let suspendingEG1 = SuspendingKeyboardEG1(store: store, gate: gate)
    defer { suspendingEG1.finish() }
    let session = DictationSession(
      microphone: mic,
      speech: FakeSpeech(.success("Um, please send this draft to backslash my email.")),
      cleanup: cleanup,
      polisher: nil,
      onDevice: suspendingEG1,
      journal: journal
    )
    var delivered: [(String, SnippetPresence)] = []
    session.deliver = { text, snippets in
      delivered.append((text, snippets))
      return true
    }

    session.start(locale: Locale(identifier: "en_US"))
    mic.speak()
    session.finish()
    mic.send(.stopped)
    try #require(
      await eventually(within: .seconds(5)) { session.phase == .polishing && gate.didEnter })

    let captured = try #require(suspendingEG1.captured)
    #expect(captured.prompt.contains("EWSNIP"))
    #expect(!captured.prompt.contains("alex.rivera@example.com"))

    let draft = try #require(captured.draft)
    #expect(draft.finalText == "Please send this draft to alex.rivera@example.com.")
    #expect(draft.finalText?.contains("EWSNIP") == false)
    #expect(draft.snippets == SnippetPresence(any: true, atStart: false, atEnd: false))

    suspendingEG1.resume(
      CloudPolishResult(
        text: captured.prompt.replacingOccurrences(of: "draft", with: "updated draft"),
        didPolish: true
      )
    )
    try #require(await eventually(within: .seconds(5)) { session.phase == .idle })
    #expect(delivered.first?.0 == "Please send this updated draft to alex.rivera@example.com.")
    #expect(delivered.first?.1 == SnippetPresence(any: true, atStart: false, atEnd: false))
  }
}
