import Foundation

/// Turns a stream of DeepSeek deltas into speakable sentences, so the first
/// sentence can be sent to TTS while the rest is still arriving.
public struct SentenceChunker {
    private let minLength: Int
    private var buffer = ""

    public init(minLength: Int = 25) {
        self.minLength = max(1, minLength)
    }

    public mutating func feed(_ delta: String) -> [String] {
        buffer += delta
        var out: [String] = []

        // Emit every complete sentence in the buffer, then keep the tail.
        while let cut = nextTerminator() {
            let candidate = String(buffer[buffer.startIndex..<cut])
            buffer.removeSubrange(buffer.startIndex..<cut)
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out.append(trimmed) }
        }
        return out
    }

    public mutating func flush() -> [String] {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return trimmed.isEmpty ? [] : [trimmed]
    }

    /// Index just past a sentence terminator that is safe to split on.
    private func nextTerminator() -> String.Index? {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let ch = buffer[index]
            guard ch == "." || ch == "!" || ch == "?" || ch == "\n" else {
                index = buffer.index(after: index)
                continue
            }

            let after = buffer.index(after: index)
            let candidate = buffer[buffer.startIndex..<after]
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if after < buffer.endIndex {
                let next = buffer[after]
                // "3.5" is a number, not a sentence break.
                if ch == "." && next.isNumber {
                    index = after
                    continue
                }
                if candidate.count >= minLength { return after }
            } else {
                // End of buffer: a trailing "." right after a digit stays put,
                // otherwise this sentence is complete.
                let previousIsDigit = index > buffer.startIndex
                    && buffer[buffer.index(before: index)].isNumber
                if !(ch == "." && previousIsDigit), candidate.count >= minLength {
                    return after
                }
            }
            index = after
        }
        return nil
    }
}
