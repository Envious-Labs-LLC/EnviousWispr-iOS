#if DEBUG
  import Foundation
  import Testing

  @testable import EnviousWisprDictation

  @Suite(.serialized)
  struct SimulatorSpeechScriptTests {
    private func makeDefaults(_ suffix: String) -> (UserDefaults, String) {
      let suite = "com.enviouswispr.tests.speechscript.\(suffix).\(UUID().uuidString)"
      let defaults = UserDefaults(suiteName: suite)!
      defaults.removePersistentDomain(forName: suite)
      return (defaults, suite)
    }

    @Test func loadsSinglePhraseAndExhaustsQueue() {
      let (defaults, suite) = makeDefaults("single")
      defer { defaults.removePersistentDomain(forName: suite) }

      SimulatorSpeechScript.loadFromProcess(
        into: defaults,
        arguments: ["EnviousWispr", "-simulatorSpeech", "Hello Priya"],
        environment: [:]
      )

      #expect(SimulatorSpeechScript.next(from: defaults) == "Hello Priya")
      #expect(SimulatorSpeechScript.next(from: defaults) == nil)
    }

    @Test func drainsMultiPhraseQueueInFIFOOrder() {
      let (defaults, suite) = makeDefaults("fifo")
      defer { defaults.removePersistentDomain(forName: suite) }

      let script = "  First phrase |||\n|||\n  Second phrase\t|||Third phrase  "
      SimulatorSpeechScript.loadFromProcess(
        into: defaults,
        arguments: ["EnviousWispr"],
        environment: [SimulatorSpeechScript.environmentKey: script]
      )

      #expect(SimulatorSpeechScript.next(from: defaults) == "First phrase")
      #expect(SimulatorSpeechScript.next(from: defaults) == "Second phrase")
      #expect(SimulatorSpeechScript.next(from: defaults) == "Third phrase")
      #expect(SimulatorSpeechScript.next(from: defaults) == nil)
    }

    @Test func launchArgumentOverridesEnvironment() {
      let (defaults, suite) = makeDefaults("precedence")
      defer { defaults.removePersistentDomain(forName: suite) }

      SimulatorSpeechScript.loadFromProcess(
        into: defaults,
        arguments: ["EnviousWispr", "-simulatorSpeech", "From argument"],
        environment: [SimulatorSpeechScript.environmentKey: "From env"]
      )

      #expect(SimulatorSpeechScript.next(from: defaults) == "From argument")
      #expect(SimulatorSpeechScript.next(from: defaults) == nil)
    }

    @Test func emptyStringClearsQueueAndAbsentLeavesUntouched() {
      let (defaults, suite) = makeDefaults("clear")
      defer { defaults.removePersistentDomain(forName: suite) }

      SimulatorSpeechScript.loadFromProcess(
        into: defaults,
        arguments: ["EnviousWispr", "-simulatorSpeech", "One|||Two"],
        environment: [:]
      )
      SimulatorSpeechScript.loadFromProcess(
        into: defaults, arguments: ["EnviousWispr"], environment: [:])
      #expect(SimulatorSpeechScript.next(from: defaults) == "One")

      SimulatorSpeechScript.loadFromProcess(
        into: defaults,
        arguments: ["EnviousWispr", "-simulatorSpeech", ""],
        environment: [:]
      )
      #expect(SimulatorSpeechScript.next(from: defaults) == nil)
    }
  }
#endif
