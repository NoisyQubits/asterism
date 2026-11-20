import Foundation

/// How to build passwords: from your own words and numbers plus random symbols.
/// Saved inside the encrypted vault, since the lists hint at how your passwords are made.
struct PasswordRecipe: Codable, Hashable {
    enum LetterCase: String, Codable, CaseIterable {
        case asWritten, title, upper, lower, mixed
        var title: String {
            switch self {
            case .asWritten: return "As Typed"
            case .title: return "Title"
            case .upper: return "UPPER"
            case .lower: return "lower"
            case .mixed: return "Mixed"
            }
        }
    }

    enum Order: String, Codable, CaseIterable {
        case wordsFirst, shuffled
        var title: String { self == .wordsFirst ? "Words First" : "Shuffled" }
    }

    static let defaultSymbols = "!@#$%&*?-_+=."
    static let separators = ["", "-", ".", "_", "@"]

    var words: [String] = []
    var numbers: [String] = []
    var symbols = PasswordRecipe.defaultSymbols
    var wordCount = 2
    var numberCount = 1
    var symbolCount = 1
    var randomDigits = 0
    var letterCase: LetterCase = .asWritten
    var order: Order = .wordsFirst
    var separator = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        words = try c.decode(.words, default: [])
        numbers = try c.decode(.numbers, default: [])
        symbols = try c.decode(.symbols, default: PasswordRecipe.defaultSymbols)
        wordCount = try c.decode(.wordCount, default: 2)
        numberCount = try c.decode(.numberCount, default: 1)
        symbolCount = try c.decode(.symbolCount, default: 1)
        randomDigits = try c.decode(.randomDigits, default: 0)
        letterCase = try c.decode(.letterCase, default: .asWritten)
        order = try c.decode(.order, default: .wordsFirst)
        separator = try c.decode(.separator, default: "")
    }

    /// Distinct symbol characters, ignoring letters, digits and spaces.
    var symbolSet: [Character] {
        var seen: [Character] = []
        for ch in symbols where !ch.isLetter && !ch.isNumber && !ch.isWhitespace && !seen.contains(ch) { seen.append(ch) }
        return seen
    }

    /// Splits "DAU, SPC ICT\nAther" into ["DAU", "SPC", "ICT", "Ather"].
    static func splitList(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",;\n\t ")).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Adds entries that aren't already there (case-insensitive). Returns how many were added.
    @discardableResult
    static func add(_ entries: [String], to list: inout [String]) -> Int {
        var n = 0
        for e in entries where !list.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) {
            list.append(e)
            n += 1
        }
        return n
    }
}

struct GeneratedPassword: Equatable {
    enum Kind { case word, number, symbol, separator }
    struct Piece: Hashable {
        var text: String
        var kind: Kind
    }
    var pieces: [Piece] = []
    var text: String { pieces.map(\.text).joined() }
}

enum PasswordGenerator {
    /// Used when the word list is empty: random letters stand in for a word.
    static let fallbackWordLength = 5

    static func generate(_ recipe: PasswordRecipe) -> GeneratedPassword {
        var rng = SystemRandomNumberGenerator()   // cryptographically secure on Apple platforms
        return generate(recipe, using: &rng)
    }

    static func generate<R: RandomNumberGenerator>(_ r: PasswordRecipe, using rng: inout R) -> GeneratedPassword {
        typealias Piece = GeneratedPassword.Piece
        var words: [Piece] = []
        for w in pick(r.wordCount, from: r.words, using: &rng) {
            words.append(Piece(text: applyCase(w, r.letterCase, using: &rng), kind: .word))
        }
        if r.words.isEmpty {
            let letters = Array("abcdefghijklmnopqrstuvwxyz")
            for _ in 0..<max(r.wordCount, 0) {
                let w = String((0..<fallbackWordLength).map { _ in letters.randomElement(using: &rng)! })
                words.append(Piece(text: applyCase(w, r.letterCase == .asWritten ? .title : r.letterCase, using: &rng), kind: .word))
            }
        }

        var numbers: [Piece] = pick(r.numberCount, from: r.numbers, using: &rng).map { Piece(text: $0, kind: .number) }
        if r.numbers.isEmpty {
            for _ in 0..<max(r.numberCount, 0) { numbers.append(Piece(text: digits(4, using: &rng), kind: .number)) }
        }
        if r.randomDigits > 0 { numbers.append(Piece(text: digits(r.randomDigits, using: &rng), kind: .number)) }

        let set = r.symbolSet
        let symbols: [Piece] = set.isEmpty ? [] : (0..<max(r.symbolCount, 0)).map { _ in
            Piece(text: String(set.randomElement(using: &rng)!), kind: .symbol)
        }

        var parts = words + numbers + symbols
        if r.order == .shuffled { parts.shuffle(using: &rng) }
        guard !r.separator.isEmpty else { return GeneratedPassword(pieces: parts) }
        var out: [Piece] = []
        for (i, p) in parts.enumerated() {
            if i > 0 { out.append(Piece(text: r.separator, kind: .separator)) }
            out.append(p)
        }
        return GeneratedPassword(pieces: out)
    }

    /// Bits of randomness, counting only the random choices, as if someone already knew your lists.
    static func bits(_ r: PasswordRecipe) -> Double {
        var bits = 0.0
        let w = max(r.wordCount, 0)
        if r.words.isEmpty {
            bits += Double(w * fallbackWordLength) * log2(26)
        } else {
            bits += log2Permutations(r.words.count, w)
        }
        if r.letterCase == .mixed { bits += Double(w) * log2(3) }
        let n = max(r.numberCount, 0)
        bits += r.numbers.isEmpty ? Double(n * 4) * log2(10) : log2Permutations(r.numbers.count, n)
        bits += Double(max(r.randomDigits, 0)) * log2(10)
        let s = r.symbolSet.isEmpty ? 0 : max(r.symbolCount, 0)
        if s > 0 { bits += Double(s) * log2(Double(r.symbolSet.count)) }
        if r.order == .shuffled {
            // Interleaving the groups: (w+n+d+s)! / (w! n! d! s!), orders inside a group are counted above.
            let d = r.randomDigits > 0 ? 1 : 0
            bits += log2Factorial(w + n + d + s) - log2Factorial(w) - log2Factorial(n + d) - log2Factorial(s)
        }
        return bits
    }

    enum Strength: Int {
        case weak, fair, good, strong
        var title: String { ["Weak", "Fair", "Good", "Strong"][rawValue] }
        init(bits: Double) {
            switch bits {
            case ..<30: self = .weak
            case ..<45: self = .fair
            case ..<60: self = .good
            default: self = .strong
            }
        }
    }

    // MARK: Helpers

    /// `count` entries, all different while the list allows it, then repeats.
    private static func pick<R: RandomNumberGenerator>(_ count: Int, from list: [String], using rng: inout R) -> [String] {
        let clean = list.filter { !$0.isEmpty }
        guard !clean.isEmpty, count > 0 else { return [] }
        var out = Array(clean.shuffled(using: &rng).prefix(count))
        while out.count < count { out.append(clean.randomElement(using: &rng)!) }
        return out
    }

    private static func digits<R: RandomNumberGenerator>(_ n: Int, using rng: inout R) -> String {
        String((0..<n).map { _ in Character(String(Int.random(in: 0...9, using: &rng))) })
    }

    private static func applyCase<R: RandomNumberGenerator>(_ word: String, _ style: PasswordRecipe.LetterCase,
                                                           using rng: inout R) -> String {
        switch style {
        case .asWritten: return word
        case .title: return word.prefix(1).uppercased() + word.dropFirst().lowercased()
        case .upper: return word.uppercased()
        case .lower: return word.lowercased()
        case .mixed:
            let pick = [PasswordRecipe.LetterCase.title, .upper, .lower].randomElement(using: &rng)!
            return applyCase(word, pick, using: &rng)
        }
    }

    private static func log2Permutations(_ n: Int, _ k: Int) -> Double {
        guard n > 0, k > 0 else { return 0 }
        var bits = 0.0
        for i in 0..<k { bits += log2(Double(max(n - i, 1))) }   // repeats once the list runs out
        return bits
    }

    private static func log2Factorial(_ n: Int) -> Double {
        n < 2 ? 0 : (2...n).reduce(0.0) { $0 + log2(Double($1)) }
    }
}
