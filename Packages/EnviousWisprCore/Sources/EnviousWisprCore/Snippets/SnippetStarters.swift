import Foundation

/// Example snippets seeded once on a brand-new install when `snippets.json` does not exist yet.
public enum SnippetStarters {
  private struct Starter {
    let id: UUID
    let trigger: String
    let expansion: String
  }

  private static let emailStarter = Starter(
    id: UUID(
      uuid: (
        0x9F, 0x1C, 0x7A, 0x20, 0x4E, 0x6B, 0x4C, 0x31,
        0x9E, 0x2A, 0x1D, 0x5B, 0x8F, 0x0A, 0x3C, 0x71
      )),
    trigger: "my email",
    expansion: "john.doe@example.com"
  )

  private static let signatureStarter = Starter(
    id: UUID(
      uuid: (
        0x72, 0xB4, 0xE8, 0xC0, 0x1F, 0x5A, 0x4D, 0x39,
        0x96, 0xC7, 0x4A, 0x0E, 0x2D, 0x8B, 0x7F, 0x15
      )),
    trigger: "my signature",
    expansion: "Thanks,\nJohn Doe"
  )

  private static let catalog: [Starter] = [emailStarter, signatureStarter]

  public static func all(createdAt: Date = Date()) -> [Snippet] {
    catalog.map { starter in
      Snippet(
        id: starter.id,
        trigger: starter.trigger,
        expansion: starter.expansion,
        createdAt: createdAt
      )
    }
  }

  public static func isUneditedExample(_ snippet: Snippet) -> Bool {
    guard let starter = catalog.first(where: { $0.id == snippet.id }) else {
      return false
    }
    return starter.trigger == snippet.trigger && starter.expansion == snippet.expansion
  }
}
