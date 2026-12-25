import Foundation
import Testing

#if os(macOS)
  @Suite("EnviousWisprCore Hygiene")
  struct DictationStoreHygieneTests {
    @Test("Zero UIKit imports exist in EnviousWisprCore Sources")
    func zeroUIKitImportsInSources() throws {
      let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
      let sourcesDir = packageRoot.appendingPathComponent("Sources", isDirectory: true)
      let enumerator = try #require(
        FileManager.default.enumerator(
          at: sourcesDir,
          includingPropertiesForKeys: [.isRegularFileKey]
        )
      )

      var swiftFiles: [URL] = []
      for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
        swiftFiles.append(fileURL)
      }
      #expect(swiftFiles.isEmpty == false)

      for fileURL in swiftFiles.sorted(by: { $0.path < $1.path }) {
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
          let trimmed = line.trimmingCharacters(in: .whitespaces)
          if trimmed.hasPrefix("//") { continue }
          #expect(
            trimmed.contains("import UIKit") == false
              && trimmed.contains("canImport(UIKit)") == false,
            "Unexpected UIKit reference in \(fileURL.lastPathComponent):\(index + 1): \(trimmed)"
          )
        }
      }
    }
  }
#endif
