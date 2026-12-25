/// What Apple's English keyboard has on its letter keys and holds under them.
enum EnglishKeys {
  static let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map(String.init) }

  /// Each letter's (row, column) for autocorrect's neighbouring-key cost, with rows shifted as
  /// the keys are.
  static let coordinates: [Character: (Double, Double)] = {
    var map: [Character: (Double, Double)] = [:]
    for (row, offset) in [0.0, 0.5, 1.5].enumerated() {
      for (column, letter) in letterRows[row].enumerated() {
        map[Character(letter)] = (Double(row), Double(column) + offset)
      }
    }
    return map
  }()

  /// Letters held for more letters, as the system English keyboard shows them (iOS 27.2
  /// simulator, every key held). The base letter comes first, then the others read from the
  /// base's side: left to right on a left-hand key, right to left on a right-hand one, where
  /// the callout opens the other way. A letter not listed holds nothing.
  static let letterHolds: [String: [String]] = [
    "w": ["w", "ŵ"],
    "e": ["e", "ë", "é", "è", "ê", "ě", "ẽ", "ē", "ė", "ę"],
    "r": ["r", "ř"],
    "t": ["t", "ț", "ť", "þ"],
    "y": ["y", "ý", "ŷ", "ÿ"],
    "u": ["u", "ū", "ǔ", "û", "ù", "ú", "ü", "ũ", "ű", "ů", "ų"],
    "i": ["i", "ǐ", "î", "ì", "í", "ï", "ĩ", "ī", "ı", "į"],
    "o": ["o", "ô", "ò", "ó", "ö", "ǒ", "œ", "ø", "õ", "ō", "ő"],
    "a": ["a", "à", "á", "â", "ä", "ǎ", "æ", "ã", "å", "ā", "ă", "ą"],
    "s": ["s", "ß", "ş", "ș", "ś", "š"],
    "d": ["d", "ď", "ð"],
    "g": ["g", "ğ", "ġ"],
    "h": ["h", "ħ"],
    "k": ["k", "ķ"],
    "l": ["l", "ł", "ļ", "ľ"],
    "z": ["z", "ź", "ž", "ż"],
    "c": ["c", "ç", "ć", "č", "ċ"],
    "n": ["n", "ñ", "ń", "ņ", "ň"],
  ]
}
