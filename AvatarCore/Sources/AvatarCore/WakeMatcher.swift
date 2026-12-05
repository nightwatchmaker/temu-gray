import Foundation

/// Result of looking for the wake phrase in a transcript.
public struct WakeMatch: Equatable {
    public let matched: Bool
    public let command: String
    public let score: Double

    public init(matched: Bool, command: String, score: Double) {
        self.matched = matched
        self.command = command
        self.score = score
    }

    public static let none = WakeMatch(matched: false, command: "", score: 0)
}

/// Finds a wake phrase in a speech transcript, tolerating the ways STT drifts.
///
/// Two tiers, because speech-to-text mangles wake phrases in two different ways:
/// 1. **Word level** — "temu grey" for "temu gray": normalized Levenshtein over
///    the words, accepted at <= 0.34.
/// 2. **Consonant skeleton** — "team a gray" for "temu gray": vowels are dropped
///    from the compacted window, so both become `tmgry`. Speech errors hit vowels
///    far more than consonants.
///
/// Both tiers require an anchor: some word in the window must look like the last
/// word of the phrase, so "the sky is gray today" cannot wake it on "gray" alone.
public enum WakeMatcher {

    struct Token {
        let norm: String
        let range: Range<String.Index>
    }

    // MARK: - Public

    public static func tokens(_ s: String) -> [String] {
        tokenize(s).map(\.norm)
    }

    public static func normalize(_ s: String) -> String {
        tokens(s).joined(separator: " ")
    }

    public static func match(transcript: String, wakePhrase: String) -> WakeMatch {
        let words = tokenize(transcript)
        let phrase = tokenize(wakePhrase).map(\.norm)
        guard !words.isEmpty, !phrase.isEmpty else { return .none }

        // "hey temu gray" also answers to "temu gray": people drop the greeting.
        var variants: [[String]] = [phrase]
        if phrase.count > 2 { variants.append(Array(phrase.dropFirst())) }

        // Tier 0: exact contiguous words, highest confidence.
        for variant in variants where variant.count <= words.count {
            for start in 0...(words.count - variant.count) {
                let window = (0..<variant.count).map { words[start + $0].norm }
                if window == variant {
                    return WakeMatch(matched: true,
                                     command: command(after: words[start + variant.count - 1], in: transcript),
                                     score: 1.0)
                }
            }
        }

        // Tiers 1 and 2: fuzzy windows.
        var best: (score: Double, last: Token)?
        for variant in variants {
            let maxSize = min(words.count, variant.count + 1)
            guard maxSize >= 1 else { continue }
            let sizes = max(1, variant.count - 1)...maxSize
            for size in sizes {
                guard size <= words.count else { continue }
                for start in 0...(words.count - size) {
                    let window = Array(words[start..<(start + size)])
                    guard anchorHolds(window, phraseLast: variant.last!, phraseLastSkeleton: skeleton(variant.last!)) else { continue }

                    let compact = window.map(\.norm).joined()
                    let variantCompact = variant.joined()

                    var windowScore = 0.0
                    let wordDistance = Double(levenshtein(compact, variantCompact))
                    let wordRatio = wordDistance / Double(max(compact.count, variantCompact.count))
                    if wordRatio <= 0.34 { windowScore = max(windowScore, 1.0 - wordRatio) }

                    let a = skeleton(compact), b = skeleton(variantCompact)
                    if !a.isEmpty, !b.isEmpty {
                        let skelRatio = Double(levenshtein(a, b)) / Double(max(a.count, b.count))
                        if skelRatio <= 0.28 { windowScore = max(windowScore, 0.75) }
                    }

                    if windowScore > (best?.score ?? 0) {
                        best = (windowScore, window.last!)
                    }
                }
            }
        }

        guard let best, best.score >= 0.66 else { return .none }
        return WakeMatch(matched: true,
                         command: command(after: best.last, in: transcript),
                         score: best.score)
    }

    // MARK: - Command extraction

    private static let fillerWords: Set<String> = ["um", "uh", "uhm", "erm", "hey", "hi", "ok", "okay", "so", "and", "please"]

    static func command(after token: Token, in transcript: String) -> String {
        var rest = String(transcript[token.range.upperBound...])
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = rest.first, ",.?!;:-–—".contains(first) {
            rest.removeFirst()
            rest = rest.trimmingCharacters(in: .whitespaces)
        }
        // "hey temu gray, um" is an ack, not a question.
        let words = tokenize(rest).map(\.norm)
        if words.allSatisfy({ fillerWords.contains($0) }) { return "" }
        return rest
    }

    // MARK: - Text helpers

    static func tokenize(_ s: String) -> [Token] {
        var out: [Token] = []
        var current = ""
        var start: String.Index?
        var index = s.startIndex

        func flush(end: String.Index) {
            guard let begin = start, !current.isEmpty else { current = ""; start = nil; return }
            out.append(Token(norm: current.lowercased(), range: begin..<end))
            current = ""
            start = nil
        }

        while index < s.endIndex {
            let ch = s[index]
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}" {
                if start == nil { start = index }
                current.append(ch)
            } else {
                flush(end: index)
            }
            index = s.index(after: index)
        }
        flush(end: s.endIndex)
        return out
    }

    /// Drops vowels so vowel-level STT errors ("temu" -> "team a") collapse.
    static func skeleton(_ s: String) -> String {
        let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
        return String(s.filter { !vowels.contains($0) })
    }

    private static func anchorHolds(_ window: [Token], phraseLast: String, phraseLastSkeleton: String) -> Bool {
        window.contains { token in
            if token.norm == phraseLast { return true }
            let ratio = Double(levenshtein(token.norm, phraseLast)) / Double(max(token.norm.count, phraseLast.count))
            if ratio <= 0.34 { return true }
            let skel = skeleton(token.norm)
            guard !skel.isEmpty, !phraseLastSkeleton.isEmpty else { return false }
            let skelRatio = Double(levenshtein(skel, phraseLastSkeleton)) / Double(max(skel.count, phraseLastSkeleton.count))
            return skelRatio <= 0.34
        }
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }
}
