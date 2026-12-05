import XCTest
@testable import AvatarCore

final class DeepSeekTests: XCTestCase {
    func testBodyDisablesThinkingAndStreams() throws {
        let data = DeepSeekRequest.body(messages: [ChatMessage(role: "user", content: "hi")])
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(obj["model"] as? String, "deepseek-flash")
        XCTAssertEqual(obj["stream"] as? Bool, true)
        XCTAssertEqual((obj["thinking"] as? [String: Any])?["type"] as? String, "disabled")
        XCTAssertEqual((obj["messages"] as! [[String: Any]]).count, 1)
    }

    func testDeltaExtraction() {
        let line = #"data: {"choices":[{"delta":{"content":"Hello"}}]}"#
        XCTAssertEqual(SSEDecoder.delta(fromLine: line), "Hello")
    }

    func testEmptyAndReasoningDeltasYieldNil() {
        XCTAssertNil(SSEDecoder.delta(fromLine: #"data: {"choices":[{"delta":{}}]}"#))
        XCTAssertNil(SSEDecoder.delta(fromLine: #"data: {"choices":[{"delta":{"reasoning_content":"hmm"}}]}"#))
        XCTAssertNil(SSEDecoder.delta(fromLine: ": keep-alive"))
    }

    func testDoneDetection() {
        XCTAssertTrue(SSEDecoder.isDone("data: [DONE]"))
        XCTAssertFalse(SSEDecoder.isDone(#"data: {"choices":[]}"#))
    }

    func testFactExtractionParsesValidJSON() throws {
        let json = #"{"facts":[{"text":"dog is called bean","kind":"fact","importance":0.8}]}"#
        let facts = try FactExtractionRequest.parse(Data(json.utf8))
        XCTAssertEqual(facts.count, 1)
        XCTAssertEqual(facts[0].text, "dog is called bean")
        XCTAssertEqual(facts[0].importance, 0.8, accuracy: 0.0001)
    }

    func testFactExtractionRejectsGarbage() {
        XCTAssertThrowsError(try FactExtractionRequest.parse(Data("not json".utf8)))
    }
}
