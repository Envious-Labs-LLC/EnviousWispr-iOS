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

/// The text around the cursor, exactly as the field holds it. It carries what the person typed,
/// so it is never written down.
public struct CursorText: Equatable, Sendable {
  public let before: String
  public let after: String
  public let hasSelection: Bool
}

/// The whole box as the keys read it now, our own typing in it. For watching what becomes of
/// dictated words. Only `TypingKeyboardView.boxNow` makes one, so what iOS last reported, which
/// lacks our typing, cannot stand in for it.
public struct BoxText: Equatable, Sendable {
  public let before: String
  public let selected: String
  public let after: String

  public var whole: String { before + selected + after }
}

extension TypingKeyboardView {
  public var boxNow: BoxText {
    let text = typedText
    return BoxText(
      before: text.before,
      selected: text.hasSelection ? routedTarget.document.selectedText ?? "" : "",
      after: text.after)
  }

  /// What iOS last reported around the cursor, never the keys' own copy of their typing.
  public var reportedText: CursorText {
    reported { cursorText(before: routedTarget.document.documentContextBeforeInput) }
  }

  /// What the keys read around the cursor now, with our own typing in it before iOS has reported
  /// that.
  public var typedText: CursorText {
    cursorText(
      before: routedTarget.isSearching
        ? routedTarget.document.documentContextBeforeInput : engine.rawTypingContext)
  }

  /// Drops the keys' copy of their own typing, so that the next report is all there is to read.
  public func forgetOwnTyping() {
    engine.forgetTypingContext()
  }

  /// Takes `count` characters back from before the cursor, which the caller has just read there.
  /// False, deleting nothing, while the keys type the emoji search instead of the field.
  public func takeBack(_ count: Int) -> Bool {
    guard !routedTarget.isSearching else { return false }
    routedTarget.document.withCachedContext { engine.takeBack(count) }
    return true
  }

  /// Holds the space after inserted text again. `spacing` is the one `insert` was given.
  public func holdSpaceAgain(
    spacing: @escaping (_ next: String, _ before: String?) -> Bool
  ) {
    guard !routedTarget.isSearching else { return }
    routedTarget.document.withCachedContext { engine.holdSpaceAgain(by: spacing) }
  }

  private func cursorText(before: String?) -> CursorText {
    CursorText(
      before: before ?? "",
      after: routedTarget.document.documentContextAfterInput ?? "",
      hasSelection: !(routedTarget.document.selectedText ?? "").isEmpty)
  }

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
