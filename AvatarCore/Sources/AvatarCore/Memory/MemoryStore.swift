import Foundation

/// On-device memory: every turn, plus the facts extracted from them, plus one
/// digest per aged-out session.
///
/// Storage is deliberately boring — an append-only `turns.jsonl` plus two small
/// JSON files written atomically. At this scale (a few thousand turns, a 2000-fact
/// cap) a database buys nothing, and files keep the whole thing testable on a Linux
/// box with no extra dependencies, which is where this code is verified.
public final class MemoryStore {

    private let directory: URL
    private let denylist: [String]
    private let lock = NSLock()

    private var turns: [Turn] = []
    private var facts: [MemoryFact] = []
    private var summaries: [MemorySummary] = []
    private var nextFactID: Int64 = 1

    private var turnsURL: URL { directory.appendingPathComponent("turns.jsonl") }
    private var factsURL: URL { directory.appendingPathComponent("facts.json") }
    private var summariesURL: URL { directory.appendingPathComponent("summaries.json") }

    public init(directory: String, denylist: [String] = []) throws {
        self.directory = URL(fileURLWithPath: directory, isDirectory: true)
        self.denylist = denylist
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        try load()
    }

    // MARK: - Turns

    public func appendTurn(_ turn: Turn) throws {
        lock.lock(); defer { lock.unlock() }
        turns.append(turn)
        let line = try JSONEncoder().encode(turn)
        if FileManager.default.fileExists(atPath: turnsURL.path) {
            let handle = try FileHandle(forWritingTo: turnsURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line + Data("\n".utf8))
        } else {
            try (line + Data("\n".utf8)).write(to: turnsURL, options: .atomic)
        }
    }

    public func recentTurns(limit: Int) throws -> [Turn] {
        lock.lock(); defer { lock.unlock() }
        guard limit > 0 else { return [] }
        return Array(turns.suffix(limit))
    }

    public func turnCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return turns.count
    }

    // MARK: - Facts

    @discardableResult
    public func insertFact(_ fact: MemoryFact) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }

        let candidateTokens = Set(Self.tokens(fact.text))
        guard !Self.containsCredential(fact.text, denylist: denylist) else {
            throw MemoryError.credentialsRejected
        }

        if let index = facts.firstIndex(where: { Self.jaccard(candidateTokens, Set(Self.tokens($0.text))) >= 0.8 }) {
            facts[index].importance = max(facts[index].importance, fact.importance)
            facts[index].lastUsed = now()
            facts[index].usedCount += 1
            try persistFacts()
            return facts[index].id
        }

        var stored = fact
        stored.id = nextFactID
        stored.created = fact.created == 0 ? now() : fact.created
        stored.lastUsed = fact.lastUsed == 0 ? now() : fact.lastUsed
        stored.usedCount = max(1, fact.usedCount)
        nextFactID += 1
        facts.append(stored)
        try persistFacts()
        return stored.id
    }

    public func allFacts() throws -> [MemoryFact] {
        lock.lock(); defer { lock.unlock() }
        return facts.sorted { $0.created > $1.created }
    }

    public func deleteFact(id: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        facts.removeAll { $0.id == id }
        try persistFacts()
    }

    public func forgetAll() throws {
        lock.lock(); defer { lock.unlock() }
        facts.removeAll()
        try persistFacts()
    }

    /// Relevance first, then importance, then recency — no embedding model needed
    /// at this scale, and the ranking is a pure function we can test.
    public func recall(_ query: String, limit: Int) throws -> [MemoryFact] {
        lock.lock(); defer { lock.unlock() }
        let queryTokens = Set(Self.tokens(query, dropStopwords: true))
        guard !queryTokens.isEmpty, limit > 0 else { return [] }

        let scored: [(MemoryFact, Double)] = facts.compactMap { fact in
            let docTokens = Set(Self.tokens(fact.text, dropStopwords: true))
            let overlap = docTokens.isEmpty ? 0 : Double(queryTokens.intersection(docTokens).count) / Double(queryTokens.count)
            guard overlap > 0 else { return nil }
            let score = 0.6 * overlap + 0.25 * fact.importance + 0.15 * Self.recency(fact.lastUsed)
            return (fact, score)
        }

        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { pair in
                var updated = pair.0
                updated.lastUsed = now()
                updated.usedCount += 1
                return updated
            }
    }

    public func pruneIfNeeded(cap: Int) throws {
        lock.lock(); defer { lock.unlock() }
        guard facts.count > cap, cap > 0 else { return }
        facts.sort {
            if $0.importance != $1.importance { return $0.importance > $1.importance }
            return $0.lastUsed > $1.lastUsed
        }
        facts = Array(facts.prefix(cap))
        try persistFacts()
    }

    // MARK: - Summaries

    public func upsertSummary(sessionID: String, text: String, ts: Double) throws {
        lock.lock(); defer { lock.unlock() }
        if let index = summaries.firstIndex(where: { $0.sessionID == sessionID }) {
            summaries[index].text = text
            summaries[index].ts = ts
        } else {
            summaries.append(MemorySummary(sessionID: sessionID, text: text, ts: ts))
        }
        try persistSummaries()
    }

    public func latestSummary(sessionID: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return summaries.first { $0.sessionID == sessionID }?.text
    }

    /// Sessions that have aged out and have no digest yet.
    public func sessionsNeedingSummary(olderThan seconds: Double, minTurns: Int) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        let cutoff = now() - seconds
        var grouped: [String: (count: Int, last: Double)] = [:]
        for turn in turns {
            let existing = grouped[turn.sessionID] ?? (0, 0)
            grouped[turn.sessionID] = (existing.count + 1, max(existing.last, turn.ts))
        }
        return grouped
            .filter { $0.value.count >= minTurns }
            .filter { $0.value.last < cutoff }
            .filter { entry in !summaries.contains { $0.sessionID == entry.key } }
            .sorted { $0.value.last < $1.value.last }
            .map(\.key)
    }

    public func turns(for sessionID: String) throws -> [Turn] {
        lock.lock(); defer { lock.unlock() }
        return turns.filter { $0.sessionID == sessionID }
    }

    // MARK: - Export / import

    struct ExportEnvelope: Codable {
        let version: Int
        let facts: [MemoryFact]
        let turns: [Turn]
        let summaries: [MemorySummary]
    }

    public func exportJSON() throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let envelope = ExportEnvelope(version: 1, facts: facts, turns: turns, summaries: summaries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    public func importJSON(_ data: Data) throws {
        lock.lock(); defer { lock.unlock() }
        guard let envelope = try? JSONDecoder().decode(ExportEnvelope.self, from: data) else {
            throw MemoryError.invalidJSON
        }
        for fact in envelope.facts where !Self.containsCredential(fact.text, denylist: denylist) {
            if let index = facts.firstIndex(where: { Self.jaccard(Set(Self.tokens($0.text)), Set(Self.tokens(fact.text))) >= 0.8 }) {
                facts[index].importance = max(facts[index].importance, fact.importance)
            } else {
                var copy = fact
                copy.id = nextFactID
                nextFactID += 1
                facts.append(copy)
            }
        }
        for summary in envelope.summaries where !summaries.contains(where: { $0.sessionID == summary.sessionID }) {
            summaries.append(summary)
        }
        for turn in envelope.turns {
            turns.append(turn)
            let line = try JSONEncoder().encode(turn)
            if FileManager.default.fileExists(atPath: turnsURL.path) {
                let handle = try FileHandle(forWritingTo: turnsURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: line + Data("\n".utf8))
                try handle.close()
            }
        }
        try persistFacts()
        try persistSummaries()
    }

    // MARK: - Persistence

    private func load() throws {
        if let data = try? Data(contentsOf: factsURL),
           let decoded = try? JSONDecoder().decode([MemoryFact].self, from: data) {
            facts = decoded
            nextFactID = (facts.map(\.id).max() ?? 0) + 1
        }
        if let data = try? Data(contentsOf: summariesURL),
           let decoded = try? JSONDecoder().decode([MemorySummary].self, from: data) {
            summaries = decoded
        }
        if let text = try? String(contentsOf: turnsURL, encoding: .utf8) {
            let decoder = JSONDecoder()
            turns = text
                .split(separator: "\n")
                .compactMap { try? decoder.decode(Turn.self, from: Data($0.utf8)) }
        }
    }

    private func persistFacts() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(facts).write(to: factsURL, options: .atomic)
    }

    private func persistSummaries() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(summaries).write(to: summariesURL, options: .atomic)
    }

    // MARK: - Text helpers

    private static let stopwords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being",
        "what", "who", "whom", "how", "why", "when", "where", "which",
        "do", "does", "did", "my", "your", "our", "their", "his", "her", "its",
        "to", "of", "in", "on", "at", "for", "and", "or", "but", "if", "then",
        "i", "you", "he", "she", "we", "they", "me", "him", "them", "it",
        "that", "this", "these", "those", "have", "has", "had", "can", "could",
        "would", "should", "will", "about", "with", "from", "there", "here",
        "am", "as", "by", "so", "not", "no", "yes", "just", "really", "please"
    ]

    static func tokens(_ text: String, dropStopwords: Bool = false) -> [String] {
        let words = WakeMatcher.tokenize(text).map(\.norm)
        guard dropStopwords else { return words }
        return words.filter { !stopwords.contains($0) }
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let union = a.union(b).count
        guard union > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(union)
    }

    static func recency(_ timestamp: Double, now: Double = Date().timeIntervalSince1970) -> Double {
        let ageDays = max(0, (now - timestamp) / 86_400)
        return pow(0.5, ageDays / 14)
    }

    static func containsCredential(_ text: String, denylist: [String]) -> Bool {
        let lowered = text.lowercased()
        let markers = ["api key", "api_key", "password", "passcode", "secret", "bearer", "sk-", "xi-api-key"]
        if markers.contains(where: { lowered.contains($0) }) { return true }
        return denylist.contains { !$0.isEmpty && lowered.contains($0.lowercased()) }
    }

    private func now() -> Double { Date().timeIntervalSince1970 }
}
