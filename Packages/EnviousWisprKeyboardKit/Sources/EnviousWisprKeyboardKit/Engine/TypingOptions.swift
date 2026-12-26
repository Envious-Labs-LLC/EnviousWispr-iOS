/// How the person wants to type. The host passes their choices on each time the keyboard comes up.
public nonisolated struct TypingOptions: Equatable, Sendable {
  /// Fixes mistakes as the person types. Suggestions show either way, and the iPhone's own text
  /// replacements expand either way.
  public var autocorrects: Bool
  /// Shifts by itself at the start of a sentence, or of each word where the field asks.
  public var capitalizes: Bool
  public var typesPeriodOnDoubleSpace: Bool
  public var vibrates: Bool

  public init(
    autocorrects: Bool = true, capitalizes: Bool = true, typesPeriodOnDoubleSpace: Bool = true,
    vibrates: Bool = false
  ) {
    self.autocorrects = autocorrects
    self.capitalizes = capitalizes
    self.typesPeriodOnDoubleSpace = typesPeriodOnDoubleSpace
    self.vibrates = vibrates
  }
}
