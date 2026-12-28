#if TESTER
  import EnviousWisprCore
  import Foundation
  import Testing

  @testable import EnviousWisprDictation

  /// Every report, in the order it came.
  @MainActor @Observable private final class Reports {
    var all: [DictationReport] = []
    var endings: [DictationReport.Ending] { all.map(\.ending) }
  }

  /// Made-up words. What each ending says, and that there is one for each dictation.
  extension PolishedDictationTests {
    private func reports(of session: DictationSession) -> Reports {
      let reports = Reports()
      session.report = { report in await MainActor.run { reports.all.append(report) } }
      return reports
    }

    private func session(
      _ speech: FakeSpeech = FakeSpeech(.success("We all met tuesday.")),
      onDevice: (any OnDevicePolishing)? = nil, polisher: FakePolisher? = nil,
      snippets: SnippetVocabulary = .empty
    ) -> DictationSession {
      let session = DictationSession(
        microphone: microphone, speech: speech, cleanup: SpeechCleanup(snippets: { snippets }),
        polisher: polisher, onDevice: onDevice, journal: journal)
      session.deliver = { [weak self] _, _ in self?.hasField ?? false }
      return session
    }

    @Test func typedWordsAreReportedOnceWithWhatPolishMadeOfThem() async throws {
      session = session(onDevice: FakeOnDevice())
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { reports.all.count == 2 })
      #expect(reports.endings == [.polishing, .typed])
      #expect(Set(reports.all.map(\.id)).count == 1)
      let first = try #require(reports.all.first)
      #expect(first.before == "We all met tuesday.")
      #expect(first.after == nil)
      #expect(first.didRun == nil)
      let last = try #require(reports.all.last)
      #expect(last.heard == "We all met tuesday.")
      #expect(last.before == "We all met tuesday.")
      #expect(last.after == "Polished here.")
      #expect(last.route == .eg1)
      #expect(last.didRun == true)
      #expect(last.wasAccepted == true)
      #expect(last.secondsRecorded == 1)
      #expect(last.secondsToWrite != nil)
      #expect(last.secondsToPolish != nil)
      #expect(last.language == "en_US")
    }

    @Test func wordsNoFieldTookAreReportedAsWaiting() async throws {
      hasField = false
      session = session()
      session.isOnClipboard = { true }
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { !reports.all.isEmpty })
      let report = try #require(reports.all.first)
      #expect(report.ending == .waiting)
      #expect(report.isOnClipboard == true)
      #expect(report.after == "We all met tuesday.")
      #expect(report.route == .none)
      #expect(report.didRun == false)
      #expect(report.skip == nil)
      // Taken later, or turned down: nothing more is told.
      session.insertWaitingText { _, _ in }
      session.cancel()
      await settle()
      #expect(reports.all.count == 1)
    }

    @Test func aFailureIsReportedOnceAndItsRetryIsAnotherDictation() async throws {
      session = session(
        FakeSpeech(.failure(.unreadableAudio), .success("We all met tuesday."), .success("Two.")))
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { reports.all.count == 1 })
      session.retry()
      #expect(await eventually { reports.all.count == 2 })
      #expect(reports.endings == [.failed, .typed])
      let failure = try #require(reports.all.first)
      #expect(failure.problem == "transcriptionFailed")
      #expect(failure.heard == nil)
      #expect(Set(reports.all.map(\.id)).count == 2)
    }

    @Test func clearingAFailureIsNotReported() async {
      session = session(FakeSpeech(.failure(.unreadableAudio)))
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { reports.all.count == 1 })
      session.cancel()
      await settle()
      #expect(reports.endings == [.failed])
    }

    @Test func aRefusalToStartIsReported() async {
      session = session()
      session.hasRoomToRecord = { false }
      let reports = reports(of: session)
      session.start(locale: Locale(identifier: "en_US"))
      microphone.send(.available(false))
      session.start(locale: Locale(identifier: "en_US"))
      #expect(await eventually { reports.all.count == 2 })
      #expect(Set(reports.all.compactMap(\.problem)) == ["notEnoughMemory", "cannotRecord"])
    }

    @Test func cancellingTellsNoWords() async throws {
      session = session(polisher: polisher)
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { self.session.phase == .polishing })
      session.cancel()
      #expect(await eventually { !reports.all.isEmpty })
      await settle()
      #expect(reports.endings == [.cancelled])
      let report = try #require(reports.all.first)
      #expect(report.heard == nil && report.before == nil && report.after == nil)
      // It had them already.
      #expect(report.didRun == nil)
    }

    @Test func aModelThatTurnedTheWordsAwayIsNotCountedAsUsed() {
      func report(_ state: OnDeviceEligibility, _ answer: CloudPolishResult) -> DictationReport {
        var report = DictationReport(startedAt: Date(), language: "en_US")
        report.eg1AtPolish = OnDeviceLook(state: state, bytesLeft: 1)
        report.didRun = nil
        report.note(answer, from: .eg1, accepted: answer.didPolish, reason: "cancelled")
        return report
      }
      func unpolished(_ guardTripped: String? = nil) -> CloudPolishResult {
        CloudPolishResult(
          text: "", didPolish: false, fallbackReason: .cancelled, guardTripped: guardTripped)
      }
      for state in [OnDeviceEligibility.noRoom, .stoppedHere, .cancelled, .held] {
        #expect(report(state, unpolished()).route == .none)
        #expect(report(state, unpolished()).didRun == false)
      }
      #expect(report(.ready, unpolished()).route == .eg1)
      // Given to it, and nobody knows how far it came.
      #expect(report(.ready, unpolished()).didRun == nil)
      #expect(report(.ready, unpolished("tooShort")).didRun == true)
    }

    @Test func aCancelledDictationNamesTheLanguageItWasSwitchedTo() async {
      session = session()
      let reports = reports(of: session)
      session.start(locale: Locale(identifier: "en_US"))
      microphone.speak()
      session.use(Locale(identifier: "es_ES"))
      session.cancel()
      #expect(await eventually { reports.all.count == 1 })
      #expect(reports.all.first?.language == "es_ES")
      #expect(reports.all.first?.didRun == false)
    }

    @Test func wordsNothingPolishesSayWhy() async throws {
      session = session(FakeSpeech(.success("Call me.")), onDevice: FakeOnDevice())
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { !reports.all.isEmpty })
      let report = try #require(reports.all.first)
      #expect(report.skip == .tooShort)
      #expect(report.route == .none)
      #expect(report.didRun == false)
    }

    @Test func wordsThatCouldNotBeSavedSaySo() async throws {
      let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      try Data().write(to: file)
      defer { try? FileManager.default.removeItem(at: file) }
      journal = DictationJournal(store: DictationStore(rootURL: file), owner: .keyboard)
      session = session(onDevice: FakeOnDevice())
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { reports.endings.last == .typed })
      #expect(reports.all.last?.skip == .draftNotSaved)
    }

    @Test func theCompanyIsNamedAsTheRouteAndAChangeOfMindAsTheReason() async {
      session = session(polisher: polisher)
      let reports = reports(of: session)
      dictate()
      #expect(await eventually { self.session.phase == .polishing })
      polisher.fail(.timedOut)
      #expect(await eventually { reports.all.count == 1 })
      #expect(reports.all.last?.route == .ownKey)
      #expect(reports.all.last?.fallbackReason == "timedOut")
      #expect(reports.all.last?.guardTripped == nil)
      #expect(reports.all.last?.didRun == nil)

      session = session(polisher: polisher)
      let later = self.reports(of: session)
      session.start(locale: Locale(identifier: "en_US"))
      microphone.speak()
      polisher.choose(nil)
      session.finish()
      microphone.send(.stopped)
      #expect(await eventually { later.all.count == 1 })
      #expect(later.all.last?.skip == .choiceChanged)
    }

    @Test func aRecordingOfAnEarlierKeyboardIsNotReported() async throws {
      let earlier = DictationJournal(store: store, owner: .keyboard)
      await earlier.begin(language: "en_US", startedAt: Date())
      await earlier.add(Data(count: SpeechAudio.bytesPerSecond))
      await earlier.settled()
      session = session()
      let reports = reports(of: session)
      await session.recover()
      #expect(await eventually { self.session.waitingText == "We all met tuesday." })
      await settle()
      #expect(reports.all.isEmpty)
    }

    /// Everything the session has asked for by now is done.
    private func settle() async {
      await journal.settled()
      for _ in 0..<20 { await Task.yield() }
    }
  }
#endif
