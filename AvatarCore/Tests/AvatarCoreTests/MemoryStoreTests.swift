import XCTest
@testable import AvatarCore

final class MemoryStoreTests: XCTestCase {
    private func store() throws -> MemoryStore {
        let path = NSTemporaryDirectory() + "mem-\(UUID().uuidString)"
        return try MemoryStore(directory: path)
    }
    private func fact(_ text: String, _ importance: Double = 0.5) -> MemoryFact {
        MemoryFact(id: 0, text: text, kind: "fact", importance: importance, created: 0, lastUsed: 0, usedCount: 0)
    }

    func testAppendAndReadTurnsNewestLast() throws {
        let s = try store()
        try s.appendTurn(Turn(sessionID: "a", role: "user", text: "hi", ts: 1))
        try s.appendTurn(Turn(sessionID: "a", role: "assistant", text: "hello", ts: 2))
        XCTAssertEqual(try s.recentTurns(limit: 10).map(\.text), ["hi", "hello"])
    }

    func testDuplicateFactsMerge() throws {
        let s = try store()
        let id1 = try s.insertFact(fact("my dog is called bean"))
        let id2 = try s.insertFact(fact("my dog is called Bean!"))
        XCTAssertEqual(id1, id2)
        XCTAssertEqual(try s.allFacts().count, 1)
        XCTAssertEqual(try s.allFacts().first!.usedCount, 2)
    }

    func testRecallRanksRelevantAboveIrrelevant() throws {
        let s = try store()
        _ = try s.insertFact(fact("my dog is called bean", 0.3))
        _ = try s.insertFact(fact("i work night shifts at the hospital", 0.9))
        let hits = try s.recall("what is my dog called", limit: 3)
        XCTAssertEqual(hits.first?.text, "my dog is called bean")
    }

    func testCredentialFactsAreRejected() throws {
        let s = try store()
        XCTAssertThrowsError(try s.insertFact(fact("my api key is sk-abc123")))
        XCTAssertTrue(try s.allFacts().isEmpty)
    }

    func testPruneDropsLowestImportance() throws {
        let s = try store()
        _ = try s.insertFact(fact("keeper", 0.9))
        _ = try s.insertFact(fact("dropper", 0.1))
        try s.pruneIfNeeded(cap: 1)
        XCTAssertEqual(try s.allFacts().map(\.text), ["keeper"])
    }

    func testExportImportRoundTrip() throws {
        let a = try store()
        _ = try a.insertFact(fact("remember this", 0.7))
        let data = try a.exportJSON()
        let b = try store()
        try b.importJSON(data)
        XCTAssertEqual(try b.allFacts().map(\.text), ["remember this"])
        XCTAssertEqual(try b.allFacts().first!.importance, 0.7, accuracy: 0.0001)
    }

    func testForgetAllEmptiesFacts() throws {
        let s = try store()
        _ = try s.insertFact(fact("x", 0.5))
        try s.forgetAll()
        XCTAssertTrue(try s.allFacts().isEmpty)
    }

    func testStaleSessionsAreTheOnesNeedingSummary() throws {
        let s = try store()
        for i in 0..<12 { try s.appendTurn(Turn(sessionID: "old", role: "user", text: "t\(i)", ts: 1_000 + Double(i))) }
        for i in 0..<12 { try s.appendTurn(Turn(sessionID: "new", role: "user", text: "t\(i)", ts: 100_000 + Double(i))) }
        try s.upsertSummary(sessionID: "new", text: "already done", ts: 100_100)
        let stale = try s.sessionsNeedingSummary(olderThan: 6 * 3600, minTurns: 10)
        XCTAssertEqual(stale, ["old"])
        XCTAssertEqual(try s.latestSummary(sessionID: "new"), "already done")
        XCTAssertNil(try s.latestSummary(sessionID: "old"))
    }

    func testMemorySurvivesReopen() throws {
        let dir = NSTemporaryDirectory() + "mem-\(UUID().uuidString)"
        let first = try MemoryStore(directory: dir)
        _ = try first.insertFact(fact("persisted fact", 0.6))
        try first.appendTurn(Turn(sessionID: "s", role: "user", text: "hello", ts: 5))

        let second = try MemoryStore(directory: dir)
        XCTAssertEqual(try second.allFacts().map(\.text), ["persisted fact"])
        XCTAssertEqual(try second.recentTurns(limit: 5).map(\.text), ["hello"])
    }
}
