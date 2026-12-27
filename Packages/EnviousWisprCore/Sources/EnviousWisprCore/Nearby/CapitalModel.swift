import Foundation

/// How likely it is that an English word keeps its capital where it stands, from the two words on
/// each side. A small model Envious Labs made for the Windows and Android apps; this is their
/// arithmetic, ported whole. The feature strings are hashed, so changing one character of one of
/// them changes the answer without a sign.
///
/// The file is the English part of that model: "EWB1", a count of 1, then "en" with its size, bias,
/// scale, an unused cut-off and one signed weight for each bucket.
struct CapitalModel: Sendable {
  static let shared: CapitalModel? = Bundle.module
    .url(forResource: "capital-model-en", withExtension: "weights")
    .flatMap { CapitalModel(contentsOf: $0) }

  private static let header = 8 + 3 + 16
  private static let edges = CharacterSet(charactersIn: ".!?,;:")

  private let data: Data
  private let bias: Float
  private let scale: Float

  init?(contentsOf url: URL) {
    guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
      data.count > Self.header, data.starts(with: Array("EWB1".utf8))
    else { return nil }
    func number(at offset: Int) -> UInt32 {
      data.withUnsafeBytes {
        UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
      }
    }
    guard number(at: 11) == UInt32(data.count - Self.header) else { return nil }
    self.data = data
    bias = Float(bitPattern: number(at: 15))
    scale = Float(bitPattern: number(at: 19))
  }

  /// 0 means certainly an ordinary word here, 1 certainly a capital. `left` ends where `words` begin.
  func keepProbability(left: String, words: String) -> Double {
    let before = Self.split(left)
    let after = Array(Self.split(words).prefix(3))
    let raw = after.first ?? ""
    let bare = raw.trimmingCharacters(in: Self.edges)
    let word = bare.lowercased()
    let p1 = Neighbour(before.last, missing: "<BOS>")
    let p2 = Neighbour(before.count > 1 ? before[before.count - 2] : nil, missing: "<BOS>")
    let n1 = Neighbour(after.count > 1 ? after[1] : nil, missing: "<EOS>")
    let n2 = Neighbour(after.count > 2 ? after[2] : nil, missing: "<EOS>")
    let letters = p1.clean.filter(\.isLetter)
    let p1AllCapitals =
      p1.raw != nil && p1.clean.count > 1 && !letters.isEmpty && letters.allSatisfy(\.isUppercase)
      ? 1 : 0
    let p1End =
      p1.raw?.last.flatMap { $0.isLetter || $0.isNumber ? nil : String($0) } ?? ""
    let n1Punctuation = n1.raw.map { $0.contains { $0.isLetter || $0.isNumber } ? 0 : 1 } ?? 0

    var sum = 0
    func add(_ feature: String) {
      let hash = feature.utf8.reduce(UInt32(0x811c_9dc5)) {
        ($0 ^ UInt32($1)) &* 0x0100_0193
      }
      let bucket = Int(hash % UInt32(data.count - Self.header))
      let weight = Int(Int8(bitPattern: data[data.startIndex + Self.header + bucket]))
      sum += hash >> 31 == 0 ? weight : -weight
    }
    add("b")
    add("w=\(word)")
    add("len=\(min(word.utf16.count, 12))")
    add("dot=\(raw.hasSuffix(".") && bare.utf16.count <= 2 ? 1 : 0)")
    add("p1=\(p1.low)")
    add("p2=\(p2.low)")
    add("p12=\(p2.low)|\(p1.low)")
    add("p1c=\(p1.capital)")
    add("p1ac=\(p1AllCapitals)")
    add("p1p=\(p1End)")
    add("n1=\(n1.low)")
    add("n2=\(n2.low)")
    add("n12=\(n1.low)|\(n2.low)")
    add("n1c=\(n1.capital)")
    add("n1p=\(n1Punctuation)")
    add("pc_nc=\(p1.capital)|\(n1.capital)")
    add("p1_w=\(p1.low)|\(word)")
    add("w_n1=\(word)|\(n1.low)")
    add("p1_n1=\(p1.low)|\(n1.low)")
    add("p1c_w=\(p1.capital)|\(word)")
    add("w_n1c=\(word)|\(n1.capital)")
    add("p2_p1c=\(p2.low)|\(p1.capital)")
    let length = word.count
    for size in stride(from: 2, through: min(5, length), by: 1) {
      let end = String(word.suffix(size))
      add("s\(size)=\(end)")
      add("p1_s\(size)=\(p1.low)|\(end)")
      if size <= 4 { add("pre\(size)=\(word.prefix(size))") }
    }
    if length == 1 {
      add("is1=1")
      add("is1_p1=\(p1.low)")
      add("is1_n1=\(n1.low)")
    }
    return 1 / (1 + exp(-(Double(bias) + Double(sum) * Double(scale))))
  }

  /// A word beside the joint; `missing` is what the model was trained to read when there is none.
  private struct Neighbour {
    let raw: String?
    let clean: String
    let low: String
    let capital: Int

    init(_ raw: String?, missing: String) {
      self.raw = raw
      clean = raw?.trimmingCharacters(in: CapitalModel.edges) ?? missing
      low = raw == nil ? missing : clean.lowercased()
      capital = raw != nil && clean.first?.isUppercase == true ? 1 : 0
    }
  }

  /// The words, without direction marks and other characters nobody sees.
  private static func split(_ text: String) -> [String] {
    String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { $0.properties.generalCategory != .format })
    )
    .split(whereSeparator: \.isWhitespace).map(String.init)
  }
}
