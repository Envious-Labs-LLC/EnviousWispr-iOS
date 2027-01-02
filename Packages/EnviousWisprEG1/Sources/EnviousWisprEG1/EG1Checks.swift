import EnviousWisprCore
import Foundation

/// Whether an answer may replace what was dictated. These are the Mac app's checks on EG-1,
/// but for a short answer to words taken back.
enum EG1Checks {
  enum Refusal: String, Error { case empty, tooLong, tooShort, answeredAQuestion, lostASymbol }

  /// The answer to type, or nil when the words stay as they were.
  static func checked(
    _ answer: String, of text: String, locale: Locale = Locale(identifier: "en")
  ) -> String? {
    try? result(answer, of: text, locale: locale).get()
  }

  /// The answer to type, or why the words stay as they were.
  static func result(
    _ answer: String, of text: String, locale: Locale = Locale(identifier: "en")
  ) -> Result<String, Refusal> {
    let polished =
      answer.replacingOccurrences(
        of: "</?transcript>", with: "", options: [.regularExpression, .caseInsensitive]
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .strippingLLMPreamble(dictation: text)
    guard !polished.isEmpty else { return .failure(.empty) }
    guard polished.count <= max(text.count * 3, 200) else { return .failure(.tooLong) }
    let baseCode = languageCode(for: locale)
    let isUnsegmented =
      baseCode.map { unsegmentedScriptLanguages.contains($0) } == true
      || (!text.unicodeScalars.contains(where: \.properties.isWhitespace)
        && containsUnsegmentedScriptScalar(text))
    if isUnsegmented {
      let inputScalars = nonWhitespaceScalarCount(in: text)
      if inputScalars >= 25,
        nonWhitespaceScalarCount(in: polished) < (inputScalars * 2 + 4) / 5,
        !SpokenTakeBack.explains(polished, of: text)
      {
        return .failure(.tooShort)
      }
    } else {
      let words = text.split(whereSeparator: \.isWhitespace).count
      if words >= 10, polished.split(whereSeparator: \.isWhitespace).count < (words * 2 + 4) / 5,
        !SpokenTakeBack.explains(polished, of: text)
      {
        return .failure(.tooShort)
      }
    }
    // A question that comes back as a statement was answered, not edited, unless the person broke
    // off asking it: "Can somebody call the, never mind, come in through the lobby."
    if looksLikeQuestion(text, locale: locale), !looksLikeQuestion(polished, locale: locale),
      !SpokenTakeBack.explains(polished, of: text, leftUnfinished: true)
    {
      return .failure(.answeredAQuestion)
    }
    // Every dictated /command or \path survives, as often as it was said.
    let kept = symbolTokens(in: polished)
    for (token, count) in symbolTokens(in: text) where kept[token, default: 0] < count {
      return .failure(.lostASymbol)
    }
    return .success(polished)
  }

  private static let unsegmentedScriptLanguages: Set<String> = [
    "ja", "zh", "yue", "cmn", "th", "lo", "my", "km",
  ]

  private static func languageCode(for locale: Locale) -> String? {
    if let code = locale.language.languageCode?.identifier.lowercased(), !code.isEmpty,
      code != "und"
    {
      if code == "cmn" || code == "yue" { return "zh" }
      if code == "nb" || code == "nn" { return "no" }
      return code
    }
    let trimmed = locale.identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty, trimmed != "und" else { return nil }
    let prefix = trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)
    guard let prefix else { return nil }
    if prefix == "cmn" || prefix == "yue" { return "zh" }
    if prefix == "nb" || prefix == "nn" { return "no" }
    return (prefix.count == 2 || prefix.count == 3) ? prefix : nil
  }

  private static func nonWhitespaceScalarCount(in text: String) -> Int {
    text.unicodeScalars.count { !$0.properties.isWhitespace }
  }

  private static func containsUnsegmentedScriptScalar(_ text: String) -> Bool {
    text.unicodeScalars.contains(where: isUnsegmentedScriptScalar)
  }

  private static func isUnsegmentedScriptScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0E00...0x0E7F,  // Thai
      0x0E80...0x0EFF,  // Lao
      0x1000...0x109F,  // Myanmar
      0x1780...0x17FF,  // Khmer
      0x19E0...0x19FF,  // Khmer Symbols
      0x3040...0x309F,  // Hiragana
      0x30A0...0x30FF,  // Katakana
      0x3100...0x312F,  // Bopomofo
      0x31F0...0x31FF,  // Katakana Phonetic Extensions
      0x3400...0x4DBF,  // CJK Unified Ideographs Extension A
      0x4E00...0x9FFF,  // CJK Unified Ideographs
      0xF900...0xFAFF,  // CJK Compatibility Ideographs
      0xFF66...0xFF9F,  // Halfwidth Katakana
      0x20000...0x2EBEF:  // CJK Unified Ideographs Extensions B-F
      return true
    default:
      return false
    }
  }

  private static func symbolTokens(in text: String) -> [String: Int] {
    let pattern = #/[/\\]+[^\s/\\,.;:!?)\]}"'‘’“”«»`*]+/#
    return text.matches(of: pattern).reduce(into: [:]) { counts, match in
      counts[match.output.lowercased(), default: 0] += 1
    }
  }

  private static func looksLikeQuestion(_ text: String, locale: Locale) -> Bool {
    if text.contains("?") || text.contains("\u{FF1F}") || text.contains("\u{00BF}") { return true }
    let baseCode = languageCode(for: locale)
    let fillers: Set<String> =
      if baseCode == nil || baseCode == "en" {
        ["um", "uh", "so", "like", "well", "okay", "ok", "hm", "hmm"]
      } else {
        ["um", "uh", "äh", "ähm", "euh", "eh", "hm", "hmm", "okay", "ok"]
      }
    let words = text.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .split(whereSeparator: \.isWhitespace)
      .map { $0.trimmingCharacters(in: .punctuationCharacters) }
      .filter { !$0.isEmpty }
      .drop { fillers.contains($0) }
    guard let first = words.first else { return false }
    let second = words.dropFirst().first ?? ""
    let pair = second.isEmpty ? "" : "\(first) \(second)"
    let start = words.prefix(6).joined(separator: " ")

    switch baseCode {
    case nil, "en":
      let auxiliaries: Set = [
        "should", "can", "do", "does", "did", "is", "are", "could", "would", "has", "have",
        "will",
      ]
      if auxiliaries.contains(first) { return true }
      // "How do we" asks. "How we handle this" does not.
      if ["how", "what", "where", "when", "who", "why"].contains(first) {
        if auxiliaries.contains(second) || ["many", "much", "long", "often"].contains(second) {
          return true
        }
      }
      return [
        "i was wondering if", "i'm wondering if", "wondering if", "whether we should",
        "do you know if", "is there a", "are we",
      ].contains { start.hasPrefix($0) }

    case "de":
      let twoWordOpeners: Set<String> = [
        "kann ich", "kannst du", "kann er", "kann sie", "kann es", "kann man", "können wir",
        "können sie", "könnte ich", "könntest du", "könnte er", "könnte sie", "könnte es",
        "könnte man", "könnten wir", "könnten sie", "darf ich", "darfst du", "darf man",
        "dürfen wir", "dürfen sie", "soll ich", "sollst du", "soll er", "soll sie", "soll es",
        "sollen wir", "sollen sie", "sollte ich", "sollten wir", "muss ich", "musst du",
        "muss man", "müssen wir", "müssen sie", "müsste ich", "müssten wir", "willst du",
        "wollen wir", "wollen sie", "möchtest du", "möchten sie", "möchten wir", "würdest du",
        "würden sie", "würden wir", "hast du", "hat er", "hat sie", "hat es", "haben wir",
        "haben sie", "hättest du", "hätten sie", "hätten wir", "bist du", "ist das", "ist es",
        "ist er", "ist sie", "sind wir", "sind sie", "wäre es", "wäre das", "wären sie",
        "gibt es", "weißt du", "wissen sie", "geht es",
      ]
      if twoWordOpeners.contains(pair) { return true }
      let wPairs: [String: Set<String>] = [
        "wie": [
          "spät", "viel", "viele", "lange", "oft", "weit", "alt", "teuer", "hoch", "kann",
          "können", "könnte", "könnten", "soll", "sollen", "ist", "sind", "war", "wird",
          "geht", "gehts", "geht's", "funktioniert", "machen", "kommt",
        ],
        "wieviel": ["kostet", "ist", "sind", "brauchen", "haben"],
        "wieviele": ["sind", "haben", "brauchen", "gibt"],
        "was": [
          "ist", "sind", "war", "waren", "wird", "kostet", "bedeutet", "heißt", "soll",
          "kann", "können", "machen", "gibt", "passiert", "meinst", "meinen", "hältst",
          "halten",
        ],
        "wo": [
          "ist", "sind", "war", "waren", "gibt", "liegt", "bleibt", "kann", "können", "finden",
          "bekomme", "bekommen",
        ],
        "wann": [
          "ist", "sind", "war", "wird", "beginnt", "fängt", "startet", "kommt", "kommen",
          "geht", "gehen", "soll", "sollen", "kann", "können", "hast", "haben", "treffen",
        ],
        "warum": [
          "ist", "sind", "war", "waren", "hat", "hast", "haben", "kann", "können", "muss",
          "müssen", "soll", "sollen", "nicht", "machst", "machen", "geht",
        ],
        "wer": [
          "ist", "sind", "war", "hat", "haben", "kann", "können", "wird", "kommt", "macht",
          "weiß",
        ],
        "welche": ["ist", "sind", "war"],
        "welcher": ["ist", "sind", "war"],
        "welches": ["ist", "sind", "war"],
      ]
      if wPairs[first]?.contains(second) == true { return true }
      return [
        "ich frage mich ob", "weißt du ob", "wissen sie ob", "können sie mir sagen",
        "kannst du mir sagen",
      ].contains { start.hasPrefix($0) }

    case "fr":
      let singleOpeners: Set<String> = [
        "est-ce", "qu'est-ce", "pouvez-vous", "peux-tu", "pourriez-vous", "pourrais-tu",
        "pouvons-nous", "puis-je", "avez-vous", "as-tu", "avons-nous", "êtes-vous", "es-tu",
        "est-il", "est-elle", "sont-ils", "sont-elles", "savez-vous", "sais-tu",
        "voulez-vous", "veux-tu", "voudriez-vous", "devez-vous", "dois-tu", "devons-nous",
        "doit-on", "faut-il", "peut-on", "allez-vous", "vas-tu",
      ]
      if singleOpeners.contains(first) { return true }
      let twoWordOpeners: Set<String> = [
        "y a-t-il", "est ce", "quel est", "quelle est", "quels sont", "quelles sont",
        "où est", "où sont", "où se", "où va", "où vas-tu", "où allez-vous", "quand est",
        "quand est-ce", "quand commence", "quand arrive", "comment est-ce", "comment puis-je",
        "comment peut-on", "comment peux-tu", "comment pouvez-vous", "comment faire",
        "comment va", "comment allez-vous", "comment vas-tu", "pourquoi est-ce",
        "pourquoi ne", "pourquoi faut-il", "pourquoi avez-vous", "pourquoi as-tu",
        "combien coûte", "combien coute", "combien est-ce", "combien font",
        "combien sommes-nous", "combien êtes-vous",
      ]
      if twoWordOpeners.contains(pair) { return true }
      return [
        "je me demande si", "tu sais si", "vous savez si", "savez-vous si", "sais-tu si",
        "combien de temps",
      ].contains { start.hasPrefix($0) }

    case "es":
      let twoWordOpeners: Set<String> = [
        "qué es", "qué son", "qué hora", "qué día", "qué pasa", "qué tal", "qué opinas",
        "qué te", "qué debemos", "qué podemos", "qué hacemos", "qué quieres", "cuál es",
        "cuáles son", "quién es", "quiénes son", "dónde está", "dónde están", "dónde queda",
        "cuándo es", "cuándo empieza", "cuándo llega", "cómo estás", "cómo está",
        "cómo funciona", "cómo puedo", "cómo podemos", "cómo se", "cuánto cuesta",
        "cuánto es", "cuánto tiempo", "cuántos son", "cuántas son", "por qué",
      ]
      if twoWordOpeners.contains(pair) { return true }
      return [
        "puedes decirme", "puede decirme", "podrías decirme", "podría decirme", "sabes si",
        "sabe si", "me pregunto si",
      ].contains { start.hasPrefix($0) }

    case "it":
      let singleOpeners: Set<String> = ["qual'è", "cos'è", "dov'è", "com'è", "quant'è"]
      if singleOpeners.contains(first) { return true }
      let twoWordOpeners: Set<String> = [
        "qual è", "qual e", "quali sono", "che cos'è", "che cosa", "cosa significa",
        "cosa ne", "che ore", "che ora", "dove si", "dove sono", "dove posso",
        "quanto costa", "quanti sono", "quante sono", "quanto tempo", "come stai",
        "come sta", "come posso", "come possiamo", "come si", "come mai", "chi è",
        "chi sono", "quando inizia", "quando arriva", "quando è",
      ]
      if twoWordOpeners.contains(pair) { return true }
      return [
        "puoi dirmi", "può dirmi", "potresti dirmi", "potrebbe dirmi", "sai dirmi",
        "sa dirmi", "sai se", "mi chiedo se",
      ].contains { start.hasPrefix($0) }

    case "pt":
      let twoWordOpeners: Set<String> = [
        "qual é", "quais são", "onde fica", "onde está", "onde estão", "onde posso",
        "quanto custa", "quanto tempo", "quantos são", "quantas são", "que horas",
        "como posso", "como podemos", "como faço", "como funciona", "como se", "como vai",
        "como você", "quando é", "quando começa", "quando chega", "por que", "por quê",
        "será que",
      ]
      if twoWordOpeners.contains(pair) { return true }
      return [
        "o que é", "o que significa", "o que você", "o que vocês", "o que acha",
        "o que devemos", "o que podemos", "você pode me dizer", "pode me dizer",
        "poderia me dizer", "você sabe se", "sabe se", "eu estava pensando se",
        "queria saber se",
      ].contains { start.hasPrefix($0) }

    case "nl":
      let twoWordOpeners: Set<String> = [
        "kun je", "kun jij", "kunt u", "kunnen we", "kunnen wij", "kunnen jullie",
        "kan ik", "kan hij", "kan zij", "kan het", "kan dat", "mag ik", "mag dat",
        "mogen we", "mogen wij", "moet ik", "moet je", "moeten we", "moeten wij",
        "wil je", "wilt u", "willen we", "willen jullie", "zou je", "zou u",
        "zouden we", "zouden jullie", "heb je", "hebt u", "heeft u", "heeft hij",
        "heeft zij", "hebben we", "hebben jullie", "ben je", "bent u", "is er",
        "is het", "is dat", "zijn er", "zijn we", "zijn jullie", "weet je", "weet u",
        "weten jullie", "gaan we", "hoe laat", "hoeveel kost", "hoeveel is",
        "hoeveel zijn", "hoe kan", "hoe kun", "hoe werkt", "hoe gaat", "wat is",
        "wat zijn", "wat kost", "wat betekent", "wat kunnen", "wat moeten", "wat wil",
        "waar is", "waar zijn", "waar kan", "waar kun", "waar ligt", "wanneer is",
        "wanneer begint", "wanneer komt", "wanneer kunnen", "waarom is", "waarom zijn",
        "waarom heb", "waarom heeft", "waarom kunnen", "waarom moeten", "wie is",
        "wie zijn", "wie heeft", "wie kan", "welke is", "welke zijn",
      ]
      if twoWordOpeners.contains(pair) { return true }
      return [
        "ik vraag me af of", "weet je of", "weet u of", "kun je me vertellen",
        "kunt u me vertellen",
      ].contains { start.hasPrefix($0) }

    default:
      return false
    }
  }
}
