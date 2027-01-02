import AVFoundation
import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Turns an audio or video file on this iPhone into text and optional SRT or WebVTT subtitles.
/// Imported media and transcripts stay in memory here and are never added to dictation history.
struct TranscribeFileView: View {
  var acceptsIncomingDelivery = false

  enum TextChoice: String, CaseIterable, Identifiable {
    case polished
    case original

    var id: String { rawValue }
  }

  struct ResultState: Equatable {
    let fileName: String
    let metadata: AudioFileDecoder.Metadata
    let mediaDurationMs: Int
    let originalText: String
    let polishedText: String?
    let subtitleSegments: [SubtitleSegment]
    let polishNote: String?

    var hasDistinctPolish: Bool {
      guard let polishedText, !polishedText.isEmpty else { return false }
      return polishedText != originalText
    }
  }

  enum Stage: Equatable {
    case choose
    case reading(fileName: String)
    case transcribing(fileName: String, metadata: AudioFileDecoder.Metadata)
    case polishing(fileName: String, metadata: AudioFileDecoder.Metadata)
    case result(ResultState)
  }

  @Environment(\.dynamicTypeSize) private var textSize
  @State private var stage: Stage = .choose
  @State private var textChoice: TextChoice = .polished
  @State private var isPickingFile = false
  @State private var errorMessage: String?
  @State private var didCopy = false
  @State private var activeTask: Task<Void, Never>?
  @State private var isExportingSubtitles = false
  @State private var subtitleDocument: SubtitleFileDocument?
  @State private var subtitleFilename = "Transcript"
  @State private var subtitleExportStatus: String?
  private let languages = LanguageList.app

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        switch stage {
        case .choose:
          chooseView
        case .reading(let fileName):
          workingView(
            fileName: fileName,
            status: String(localized: "Reading audio"),
            metadata: nil
          )
        case .transcribing(let fileName, let metadata):
          workingView(
            fileName: fileName,
            status: String(localized: "Writing"),
            metadata: metadata
          )
        case .polishing(let fileName, let metadata):
          workingView(
            fileName: fileName,
            status: String(localized: "Polishing"),
            metadata: metadata
          )
        case .result(let result):
          resultView(result)
        }
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Transcribe a file")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: IncomingAudioFile.shared.deliverableID, initial: true) { _, id in
      guard acceptsIncomingDelivery,
        let id,
        let file = IncomingAudioFile.shared.consumePending(id: id)
      else { return }
      startTranscribing(
        url: file.fileURL,
        cleanupURL: file.stagingDirectoryURL,
        allowCloudPolish: false
      )
    }
    .task { await languages.refresh() }
    .task(id: didCopy) {
      guard didCopy else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { didCopy = false }
    }
    .onDisappear { cancelActiveWork() }
    .fileImporter(
      isPresented: $isPickingFile,
      allowedContentTypes: AudioFileDecoder.supportedContentTypes,
      allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls):
        if let url = urls.first {
          startTranscribing(url: url, cleanupURL: nil)
        }
      case .failure:
        errorMessage = String(localized: "Could not open that file.")
      }
    }
    .fileExporter(
      isPresented: $isExportingSubtitles,
      document: subtitleDocument,
      contentType: subtitleDocument?.contentType ?? .plainText,
      defaultFilename: subtitleFilename
    ) { exportResult in
      switch exportResult {
      case .success:
        subtitleExportStatus = String(localized: "Subtitles saved.")
        UIAccessibility.announce(String(localized: "Subtitles saved."))
      case .failure:
        subtitleExportStatus = String(localized: "Could not save the subtitle file.")
      }
    }
  }

  // MARK: - Choose State

  private var chooseView: some View {
    VStack(alignment: .leading, spacing: 14) {
      Card(spacing: 12) {
        if !textSize.isAccessibilitySize {
          CardSymbol(name: "waveform.and.magnifyingglass")
        }
        Text("Turn an audio or video file into text")
          .font(.headline(20, like: .title3))
          .accessibilityAddTraits(.isHeader)
        Text("Up to 30 minutes. Audio stays on this iPhone.")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)

        Divider().overlay(Color(Palette.line))

        VStack(alignment: .leading, spacing: 4) {
          Text("Language: \(languages.current.nameInApp)")
          Text(polishDisclosure)
        }
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
      }

      if let errorMessage {
        Card(spacing: 6) {
          Text(errorMessage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.problem))
            .accessibilityIdentifier("transcribe file error")
        }
      }

      Button("Choose audio or video") {
        errorMessage = nil
        isPickingFile = true
      }
      .buttonStyle(.main)
      .accessibilityIdentifier("choose audio or video")

      #if targetEnvironment(simulator)
        if let fixtureSetting = simulatorFixtureSetting {
          Button("Use test recording") {
            startSimulatorFixture(fixtureSetting)
          }
          .buttonStyle(.second)
          .accessibilityIdentifier("use test recording")
        }
      #endif
    }
  }

  // MARK: - Working State

  private func workingView(
    fileName: String,
    status: String,
    metadata: AudioFileDecoder.Metadata?
  ) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Card(spacing: 12) {
        HStack(spacing: 12) {
          ProgressView()
          VStack(alignment: .leading, spacing: 4) {
            Text(status)
              .font(.headline)
              .accessibilityIdentifier("transcribe file status")
            Text(verbatim: fileName)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.secondaryText))
              .lineLimit(2)
              .accessibilityLabel(Self.spokenFileName(fileName))
          }
        }
        if let metadata {
          Text(metadataSummary(metadata))
            .font(.footnote)
            .foregroundStyle(Color(Palette.secondaryText))
        }
      }

      Button("Cancel") {
        cancelActiveWork()
      }
      .buttonStyle(.second)
      .accessibilityIdentifier("cancel file transcription")
    }
  }

  // MARK: - Result State

  @ViewBuilder private func resultView(_ result: ResultState) -> some View {
    let displayed = displayedText(for: result)

    Card(spacing: 10) {
      Text(verbatim: result.fileName)
        .font(.headline)
        .lineLimit(2)
        .accessibilityLabel(Self.spokenFileName(result.fileName))
      Text(metadataSummary(result.metadata))
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
    }

    if result.hasDistinctPolish {
      Picker("Version", selection: $textChoice) {
        Text("Polished").tag(TextChoice.polished)
        Text("Original").tag(TextChoice.original)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("transcribe file version")
    }

    Card(spacing: 8) {
      Text(verbatim: displayed)
        .font(.dictation(displayed, in: textSize))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("transcribed file text")
    }

    if let polishNote = result.polishNote {
      Text(polishNote)
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .padding(.horizontal, 6)
    }

    ButtonPair {
      ShareLink(item: displayed)
        .buttonStyle(.second)
        .accessibilityLabel("Share")
        .accessibilityIdentifier("share file transcript")
    } main: {
      Button(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc") {
        UIPasteboard.general.string = displayed
        didCopy = true
        UIAccessibility.announce(String(localized: "Copied"))
      }
      .buttonStyle(.main)
      .accessibilityIdentifier("copy file transcript")
    }

    if !result.subtitleSegments.isEmpty {
      Card(spacing: 12) {
        Text("Subtitles")
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
        Text(
          result.hasDistinctPolish
            ? "Subtitles use the original transcript and timing."
            : "Export timed captions for video."
        )
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))

        ButtonPair {
          Button("Export SRT") {
            exportSubtitles(from: result, format: .srt)
          }
          .buttonStyle(.second)
          .accessibilityIdentifier("export srt")
        } main: {
          Button("Export WebVTT") {
            exportSubtitles(from: result, format: .vtt)
          }
          .buttonStyle(.second)
          .accessibilityIdentifier("export webvtt")
        }

        if let subtitleExportStatus {
          Text(subtitleExportStatus)
            .font(.footnote)
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityIdentifier("subtitle export status")
        }
      }
    }

    Button("Transcribe another file") {
      resetToChoose()
    }
    .buttonStyle(.second)
    .accessibilityIdentifier("transcribe another file")
  }

  // MARK: - Helpers & Pipeline

  private var polishDisclosure: String {
    if ModelOffer.isOn, OnDevicePolish.choice.isChosen {
      return String(localized: "AI polish: On this iPhone (EG-1)")
    }
    if let model = DictationSetup.polisher.chosenModel {
      return String(localized: "AI polish: Sends text to \(model.provider.name)")
    }
    return String(localized: "AI polish: Off")
  }

  private func displayedText(for result: ResultState) -> String {
    if result.hasDistinctPolish, textChoice == .polished, let polished = result.polishedText {
      return polished
    }
    return result.originalText
  }

  private func metadataSummary(_ metadata: AudioFileDecoder.Metadata) -> String {
    let duration = Self.durationFormatter.string(from: metadata.seconds) ?? "0:00"
    let size = ByteCountFormatter.string(fromByteCount: metadata.byteCount, countStyle: .file)
    let channels =
      metadata.channelCount == 1
      ? String(localized: "mono")
      : (metadata.channelCount == 2
        ? String(localized: "stereo")
        : String(localized: "\(metadata.channelCount) ch"))
    return "\(duration), \(metadata.codec), \(channels), \(size)"
  }

  private static func spokenFileName(_ name: String) -> String {
    let stem = SubtitleExporter.defaultFileStem(for: name, fallback: name)
    let words =
      stem
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: "_", with: " ")
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    let ext = (name as NSString).pathExtension
    if ext.isEmpty {
      return String(localized: "File \(words)")
    }
    return String(localized: "\(words) (\(ext.uppercased()) file)")
  }

  private static let durationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.hour, .minute, .second]
    formatter.zeroFormattingBehavior = [.pad]
    return formatter
  }()

  private func cancelActiveWork() {
    activeTask?.cancel()
    activeTask = nil
    if case .result = stage { return }
    stage = .choose
  }

  private func resetToChoose() {
    activeTask?.cancel()
    activeTask = nil
    errorMessage = nil
    subtitleExportStatus = nil
    didCopy = false
    textChoice = .polished
    stage = .choose
  }

  private func startTranscribing(url: URL, cleanupURL: URL?, allowCloudPolish: Bool = true) {
    activeTask?.cancel()
    errorMessage = nil
    subtitleExportStatus = nil
    didCopy = false
    textChoice = .polished
    let fileName =
      url.lastPathComponent.isEmpty ? String(localized: "Recording") : url.lastPathComponent
    let locale = languages.current
    let speech = DictationSetup.speech
    let polisher = DictationSetup.polisher
    let cleanupSettings = CleanupSettingsStore(appGroup: appGroup)?.read() ?? CleanupSettings()
    let customWords = CustomDictionaryStore.words(in: appGroup)
    let usesOnDevicePolish = ModelOffer.isOn && OnDevicePolish.choice.isChosen
    let cloudModel = allowCloudPolish && !usesOnDevicePolish ? polisher.chosenModel : nil
    let onDevice = OnDevicePolish.choice

    stage = .reading(fileName: fileName)
    activeTask = Task {
      defer {
        if let cleanupURL { try? FileManager.default.removeItem(at: cleanupURL) }
        if !Task.isCancelled { activeTask = nil }
      }
      do {
        let decoded = try await AudioFileDecoder.decode(url: url)
        try Task.checkCancellation()
        stage = .transcribing(fileName: fileName, metadata: decoded.metadata)

        let timed = try await speech.transcribeTimed(decoded.pcmData, locale: locale)
        try Task.checkCancellation()

        let cleaned = Self.cleanTimedTranscription(
          timed,
          locale: locale,
          cleanupSettings: cleanupSettings,
          customWords: customWords
        )
        guard !cleaned.originalText.isEmpty else {
          errorMessage = String(localized: "Nothing was heard in this file.")
          stage = .choose
          return
        }

        let mediaDurationMs = max(1, Int((decoded.metadata.seconds * 1_000.0).rounded()))
        var polishedText: String?
        var polishNote: String?

        let polishTarget: (source: PolishProblem.Source, model: CloudPolishModel?)? =
          if usesOnDevicePolish {
            (.thisIPhone, nil)
          } else if let cloudModel {
            (.company(cloudModel.provider), cloudModel)
          } else {
            nil
          }

        if let polishTarget, AIPolish.isLongEnough(cleaned.originalText, locale: locale) {
          stage = .polishing(fileName: fileName, metadata: decoded.metadata)
          let timeout = DictationSession.Limits().polish
          let answer: CloudPolishResult =
            if let model = polishTarget.model {
              await polisher.polish(cleaned.originalText, with: model, locale: locale) {
                try await Task.sleep(for: timeout)
              }
            } else {
              await onDevice.polish(cleaned.originalText, locale: locale) {
                try await Task.sleep(for: timeout)
              }
            }
          if answer.didPolish, !answer.text.isEmpty {
            polishedText = SpeechCleanup.applyingUKSpellingIfNeeded(
              answer.text,
              locale: locale,
              customWords: customWords
            )
          } else {
            polishNote = PolishProblem(source: polishTarget.source, result: answer)?.explanation
          }
          try Task.checkCancellation()
        }

        stage = .result(
          ResultState(
            fileName: fileName,
            metadata: decoded.metadata,
            mediaDurationMs: mediaDurationMs,
            originalText: cleaned.originalText,
            polishedText: polishedText,
            subtitleSegments: cleaned.segments,
            polishNote: polishNote
          )
        )
      } catch is CancellationError {
        return
      } catch let rejection as AudioFileDecoder.Rejection {
        guard !Task.isCancelled else { return }
        errorMessage = Self.message(for: rejection)
        stage = .choose
      } catch let failure as SpeechFailure {
        guard !Task.isCancelled else { return }
        errorMessage = Self.message(for: failure, locale: locale)
        stage = .choose
      } catch {
        guard !Task.isCancelled else { return }
        errorMessage = String(localized: "Could not transcribe this file.")
        stage = .choose
      }
    }
  }

  private func exportSubtitles(from result: ResultState, format: SubtitleFormat) {
    switch SubtitleExporter.export(
      segments: result.subtitleSegments,
      format: format,
      mediaDurationMs: result.mediaDurationMs
    ) {
    case .success(let exported):
      subtitleDocument = SubtitleFileDocument(text: exported.text, format: format)
      subtitleFilename = SubtitleExporter.defaultFileStem(for: result.fileName)
      subtitleExportStatus = nil
      isExportingSubtitles = true
    case .failure(.emptyText):
      subtitleExportStatus = String(localized: "There is no speech text to export.")
    case .failure(.invalidTiming):
      subtitleExportStatus = String(localized: "Timing is unavailable for this recording.")
    }
  }

  private nonisolated static func cleanTimedTranscription(
    _ timed: TimedTranscription,
    locale: Locale,
    cleanupSettings: CleanupSettings,
    customWords: [CustomWordEntry]
  ) -> (originalText: String, segments: [SubtitleSegment]) {
    guard timed.text.contains(where: { $0.isLetter || $0.isNumber }) else {
      return (originalText: "", segments: [])
    }
    let options = TextCleanupOptions(
      language: locale.identifier,
      removeFillers: cleanupSettings.isOn,
      spokenPunctuation: cleanupSettings.isOn && cleanupSettings.spokenPunctuation,
      normalizeText: cleanupSettings.isOn
    )
    let cleanup = TextCleanup(dictionary: customWords, options: options)
    var subtitleSegments: [SubtitleSegment] = []
    subtitleSegments.reserveCapacity(timed.segments.count)
    for segment in timed.segments {
      let cleaned = cleanup.clean(segment.text).trimmingCharacters(in: .whitespacesAndNewlines)
      guard cleaned.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
      subtitleSegments.append(
        SubtitleSegment(startMs: segment.startMs, endMs: segment.endMs, text: cleaned))
    }
    let joined = subtitleSegments.map(\.text).joined(separator: " ")
    let fallbackCleaned = cleanup.clean(timed.text).trimmingCharacters(in: .whitespacesAndNewlines)
    let originalText =
      !joined.isEmpty
      ? joined
      : (fallbackCleaned.contains(where: { $0.isLetter || $0.isNumber }) ? fallbackCleaned : "")
    return (originalText: originalText, segments: subtitleSegments)
  }

  private static func message(for rejection: AudioFileDecoder.Rejection) -> String {
    switch rejection {
    case .protectedContent:
      String(localized: "This file is copy-protected and cannot be read.")
    case .noAudioTrack:
      String(localized: "This file has no audio track.")
    case .noAudio:
      String(localized: "No audio was found in this file.")
    case .tooLong:
      String(localized: "This file is longer than 30 minutes.")
    case .unreadable, .decodeFailed:
      String(localized: "Could not read this file. Try another audio or video file.")
    }
  }

  private static func message(for failure: SpeechFailure, locale: Locale) -> String {
    switch failure {
    case .languageNotInstalled:
      String(localized: "Download \(locale.shortName) on Home, then try again.")
    case .languageNotSupported:
      String(localized: "This language is not supported on this iPhone.")
    case .unreadableAudio:
      String(localized: "Could not read the audio in this file.")
    }
  }

  #if targetEnvironment(simulator)
    private var simulatorFixtureSetting: String? {
      let raw = UserDefaults.standard.string(forKey: "simulatorAudioFixture")
      guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
      else { return nil }
      return trimmed
    }

    private func startSimulatorFixture(_ setting: String) {
      if FileManager.default.fileExists(atPath: setting) {
        startTranscribing(url: URL(fileURLWithPath: setting), cleanupURL: nil)
        return
      }
      let folderURL = FileManager.default.temporaryDirectory
        .appending(path: "ew-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
      let fileURL = folderURL.appending(path: "sample-recording.wav")
      do {
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try Self.writeSimulatorWAV(to: fileURL, durationSeconds: 2.0)
        startTranscribing(url: fileURL, cleanupURL: folderURL)
      } catch {
        try? FileManager.default.removeItem(at: folderURL)
        errorMessage = String(localized: "Could not create the test recording.")
      }
    }

    private static func writeSimulatorWAV(to url: URL, durationSeconds: Double) throws {
      let sampleRate = SpeechAudio.sampleRate
      guard
        let format = AVAudioFormat(
          commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
      else { throw AudioFileDecoder.Rejection.decodeFailed("format") }
      let file = try AVAudioFile(forWriting: url, settings: format.settings)
      let frames = AVAudioFrameCount((sampleRate * durationSeconds).rounded())
      guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
        throw AudioFileDecoder.Rejection.decodeFailed("buffer")
      }
      buffer.frameLength = frames
      if let channel = buffer.floatChannelData?[0] {
        for frame in 0..<Int(frames) {
          channel[frame] = Float(sin(2.0 * Double.pi * 220.0 * Double(frame) / sampleRate) * 0.25)
        }
      }
      try file.write(from: buffer)
    }
  #endif
}

private struct SubtitleFileDocument: FileDocument {
  static var readableContentTypes: [UTType] { [srtType, vttType, .plainText] }

  static let srtType = UTType(filenameExtension: "srt") ?? .plainText
  static let vttType = UTType(filenameExtension: "vtt") ?? .plainText

  let text: String
  let contentType: UTType

  init(text: String, format: SubtitleFormat) {
    self.text = text
    self.contentType = format == .srt ? Self.srtType : Self.vttType
  }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents,
      let text = String(data: data, encoding: .utf8)
    else {
      throw CocoaError(.fileReadCorruptFile)
    }
    self.text = text
    self.contentType = configuration.contentType
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: Data(text.utf8))
  }
}

#Preview {
  NavigationStack {
    TranscribeFileView()
  }
}
