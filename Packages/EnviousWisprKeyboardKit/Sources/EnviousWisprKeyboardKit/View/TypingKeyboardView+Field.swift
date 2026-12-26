import UIKit

/// The field as the keys read it, from what iOS last reported of it. It carries what the person
/// typed, so it is never written down.
public struct ReportedField: Equatable, Sendable {
  /// The field's `documentIdentifier`. Nil while the app being typed in is replacing its state,
  /// and before iOS has reported anything.
  public let document: UUID?
  public let keyboardType: Int
  public let returnKeyType: Int
  /// Before the cursor, with our own typing in it before iOS has reported that.
  public let before: String
  public let after: String
  public let hasSelection: Bool
  /// A password or one time code field, or the emoji search, which takes the typing instead.
  public let isPrivate: Bool
}

extension TypingKeyboardView {
  public var reportedField: ReportedField {
    reported {
      let target = routedTarget.document
      let type = target.textContentType
      return ReportedField(
        document: currentDocumentIdentifier,
        keyboardType: target.keyboardType?.rawValue ?? 0,
        returnKeyType: target.returnKeyType?.rawValue ?? 0,
        before: routedTarget.isSearching ? "" : engine.typingContext ?? "",
        after: target.documentContextAfterInput ?? "",
        hasSelection: !(target.selectedText ?? "").isEmpty,
        isPrivate: routedTarget.isSearching || target.isSecureTextEntry == true
          || type == .password || type == .newPassword || type == .oneTimeCode)
    }
  }

  /// Everything `body` reads of the field is what iOS last reported, not a new question to the app
  /// being typed in.
  public func withReportedField(_ body: () -> Void) {
    reported(body)
  }

  /// Whether the change just reported is our own typing coming back.
  public var isReportOfOwnTyping: Bool {
    reported { engine.isOwnEditEcho || engine.isSeparatorEcho }
  }

  /// iOS says which box the cursor is really in only when asked to move it.
  public func moveCursor(by offset: Int) {
    routedTarget.document.adjustTextPosition(byCharacterOffset: offset)
  }

  private func reported<T>(_ body: () -> T) -> T {
    documentTarget.map { $0.withSnapshotContext(body) } ?? body()
  }
}
