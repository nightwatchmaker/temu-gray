import XCTest
@testable import AvatarCore

final class ContextAssemblerTests: XCTestCase {
    private func turns(_ n: Int, words: Int = 40) -> [Turn] {
        (0..<n).map { Turn(sessionID: "s", role: $0 % 2 == 0 ? "user" : "assistant",
                           text: Array(repeating: "word", count: words).joined(separator: " ") + " \($0)", ts: Double($0)) }
    }

    func testSystemPromptIsFirstAndCarriesFacts() {
        var b = PromptBudget(); b.recallFacts = 2
        let facts = [MemoryFact(id: 1, text: "dog is called bean", kind: "fact", importance: 0.8, created: 0, lastUsed: 0, usedCount: 0)]
        let out = ContextAssembler.assemble(persona: "You are Temu.", facts: facts, turns: [], recap: nil, utterance: "hi", budget: b)
        XCTAssertEqual(out.messages.first?.role, "system")
        XCTAssertTrue(out.messages.first!.content.contains("You are Temu."))
        XCTAssertTrue(out.messages.first!.content.contains("dog is called bean"))
        XCTAssertEqual(out.messages.last, ChatMessage(role: "user", content: "hi"))
    }

    func testRecapSitsBetweenSystemAndVerbatimTurns() {
        var b = PromptBudget(); b.verbatimTurns = 2
        let out = ContextAssembler.assemble(persona: "P", facts: [], turns: turns(4), recap: "they talked about beans", utterance: "go on", budget: b)
        XCTAssertEqual(out.messages.count, 5)
        XCTAssertEqual(out.messages[1].role, "system")
        XCTAssertEqual(out.messages[1].content, "Summary of earlier conversation: they talked about beans")
        XCTAssertTrue(out.recapUsed)
    }

    func testOnlyLastNVerbatimTurnsAreSent() {
        var b = PromptBudget(); b.verbatimTurns = 3
        let out = ContextAssembler.assemble(persona: "P", facts: [], turns: turns(10), recap: nil, utterance: "q", budget: b)
        XCTAssertEqual(out.messages.filter { $0.role != "system" }.count, 4)
        let joined = out.messages.map(\.content).joined()
        XCTAssertTrue(joined.contains(" 9"))
        XCTAssertFalse(joined.contains(" 0 "))
    }

    func testCompressionPlanIsNilUnderBudget() {
        var b = PromptBudget(); b.maxInputTokens = 100_000
        XCTAssertTrue(ContextAssembler.compressionPlan(turns: turns(10), budget: b).isEmpty)
    }

    func testCompressionPlanTakesOldestHalfOverBudget() {
        var b = PromptBudget(); b.maxInputTokens = 300; b.verbatimTurns = 4
        let plan = ContextAssembler.compressionPlan(turns: turns(8, words: 60), budget: b)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertEqual(plan.first?.text.hasSuffix("0"), true)
    }

    func testEstimateTokensScalesWithLength() {
        XCTAssertEqual(ContextAssembler.estimateTokens(""), 0)
        XCTAssertGreaterThan(ContextAssembler.estimateTokens(String(repeating: "a", count: 400)), 90)
    }
}
