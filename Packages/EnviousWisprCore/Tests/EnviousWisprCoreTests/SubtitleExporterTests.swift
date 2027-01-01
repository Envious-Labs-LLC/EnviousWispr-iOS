import Foundation
import Testing

@testable import EnviousWisprCore

struct SubtitleExporterTests {
  @Test func formatsSRTWithCommaTimestamps() throws {
    let segments = [
      SubtitleSegment(startMs: 0, endMs: 2_500, text: "Hello world."),
      SubtitleSegment(startMs: 3_661_045, endMs: 3_665_500, text: "Next line."),
    ]
    let result = try SubtitleExporter.export(segments: segments, format: .srt).get()
    #expect(
      result.text
        == """
        1
        00:00:00,000 --> 00:00:02,500
        Hello world.

        2
        01:01:01,045 --> 01:01:05,500
        Next line.

        """
    )
    #expect(result.data == Data(result.text.utf8))
  }

  @Test func formatsWebVTTWithHeaderAndDotTimestamps() throws {
    let segments = [
      SubtitleSegment(startMs: 500, endMs: 2_750, text: "Good morning.")
    ]
    let result = try SubtitleExporter.export(segments: segments, format: .vtt).get()
    #expect(
      result.text
        == """
        WEBVTT

        1
        00:00:00.500 --> 00:00:02.750
        Good morning.

        """
    )
  }

  @Test func wrapsLinesAt42GraphemesAndMax2LinesPerCue() throws {
    let longText =
      "This sentence is intentionally long so that it must wrap cleanly across multiple lines and even split into a second cue."
    let segments = [
      SubtitleSegment(startMs: 0, endMs: 8_000, text: longText)
    ]
    let result = try SubtitleExporter.export(segments: segments, format: .srt).get()
    #expect(result.cues.count >= 2)
    for cue in result.cues {
      #expect(cue.lines.count <= SubtitleExporter.maxLinesPerCue)
      for line in cue.lines {
        #expect(line.count <= SubtitleExporter.maxLineGraphemes)
      }
      #expect(cue.endMs > cue.startMs)
    }
    for index in 1..<result.cues.count {
      #expect(result.cues[index].startMs >= result.cues[index - 1].endMs)
    }
    let joined = result.cues.flatMap(\.lines).joined(separator: " ")
    #expect(joined == longText)
  }

  @Test func wrapsCJKAt20GraphemesPerLine() throws {
    let cjk = "これは日本語の字幕テスト用のとても長い文章ですので二行または複数に分かれます。"
    let segments = [
      SubtitleSegment(startMs: 0, endMs: 6_000, text: cjk)
    ]
    let result = try SubtitleExporter.export(segments: segments, format: .vtt).get()
    #expect(!result.cues.isEmpty)
    for cue in result.cues {
      #expect(cue.lines.count <= SubtitleExporter.maxLinesPerCue)
      for line in cue.lines {
        #expect(line.count <= SubtitleExporter.maxCJKLineGraphemes)
      }
    }
  }

  @Test func sanitizesNewlinesAndArrowTokensInBothFormats() throws {
    let segments = [
      SubtitleSegment(
        startMs: 0,
        endMs: 4_000,
        text: "First line\r\nSecond line\n00:00:01,000 --> 00:00:02,000 <tag>"
      )
    ]

    let srt = try SubtitleExporter.export(segments: segments, format: .srt).get()
    let srtLines = srt.cues.flatMap(\.lines)
    #expect(srtLines.allSatisfy { !$0.contains("\n") && !$0.contains("\r") && !$0.contains("-->") })
    #expect(!srt.text.contains("\n\n\n"))
    let srtTimingLines = srt.text.components(separatedBy: "\n").filter { $0.contains("-->") }
    #expect(srtTimingLines.count == 1)
    #expect(srt.text.contains("<\u{200B}tag>"))

    let vtt = try SubtitleExporter.export(segments: segments, format: .vtt).get()
    let vttTimingLines = vtt.text.components(separatedBy: "\n").filter { $0.contains("-->") }
    #expect(vttTimingLines.count == 1)
    #expect(vtt.text.contains("&lt;tag&gt;"))
  }

  @Test func repairsOverlappingAndOutOfOrderSegmentsMonotonically() throws {
    let segments = [
      SubtitleSegment(startMs: 2_500, endMs: 5_000, text: "Second spoken phrase."),
      SubtitleSegment(startMs: 0, endMs: 3_200, text: "First spoken phrase."),
      SubtitleSegment(startMs: 2_500, endMs: 4_000, text: "Duplicate start overlap."),
    ]
    let result = try SubtitleExporter.export(segments: segments, format: .srt).get()
    #expect(result.cues.count == 3)
    for idx in 0..<result.cues.count {
      #expect(result.cues[idx].startMs >= 0)
      #expect(result.cues[idx].endMs > result.cues[idx].startMs)
      if idx > 0 {
        #expect(result.cues[idx].startMs >= result.cues[idx - 1].endMs)
      }
    }
  }

  @Test func refusesEmptyOrWhitespaceSegments() {
    let empty = SubtitleExporter.export(segments: [], format: .srt)
    #expect(empty == .failure(.emptyText))

    let whitespace = SubtitleExporter.export(
      segments: [SubtitleSegment(startMs: 0, endMs: 1_000, text: " \n\t ")],
      format: .vtt
    )
    #expect(whitespace == .failure(.emptyText))
  }

  @Test func refusesNegativeOrZeroDurationTiming() {
    let negativeStart = SubtitleExporter.export(
      segments: [SubtitleSegment(startMs: -10, endMs: 1_000, text: "Oops")],
      format: .srt
    )
    #expect(negativeStart == .failure(.invalidTiming))

    let zeroSpan = SubtitleExporter.export(
      segments: [SubtitleSegment(startMs: 500, endMs: 500, text: "Zero")],
      format: .vtt
    )
    #expect(zeroSpan == .failure(.invalidTiming))

    let badMediaDuration = SubtitleExporter.export(
      segments: [SubtitleSegment(startMs: 0, endMs: 500, text: "Hello")],
      format: .srt,
      mediaDurationMs: 0
    )
    #expect(badMediaDuration == .failure(.invalidTiming))
  }

  @Test func stripsMediaExtensionsFromDefaultFileStem() {
    #expect(SubtitleExporter.defaultFileStem(for: "interview.m4a") == "interview")
    #expect(SubtitleExporter.defaultFileStem(for: "clip.mov.vtt") == "clip")
    #expect(SubtitleExporter.defaultFileStem(for: "  ", fallback: "Recording") == "Recording")
  }
}
