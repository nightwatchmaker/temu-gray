import XCTest
@testable import AvatarCore

final class SentenceChunkerTests: XCTestCase {
    func testSplitsOnSentenceEndOnceLongEnough() {
        var c = SentenceChunker(minLength: 10)
        XCTAssertEqual(c.feed("Hello there friend. How"), ["Hello there friend."])
        XCTAssertEqual(c.feed(" are you?"), ["How are you?"])
    }

    func testDoesNotSplitDecimalNumbers() {
        var c = SentenceChunker(minLength: 5)
        XCTAssertEqual(c.feed("It costs 3.5 dollars. Next"), ["It costs 3.5 dollars."])
    }

    func testShortRemainderIsHeldUntilFlush() {
        var c = SentenceChunker(minLength: 40)
        XCTAssertEqual(c.feed("Short one. Another short."), [])
        XCTAssertEqual(c.flush(), ["Short one. Another short."])
    }

    func testStreamingInOneCharacterChunksMatchesWholeFeed() {
        var c = SentenceChunker(minLength: 10)
        var out: [String] = []
        for ch in "One fine sentence. Another one here!" { out += c.feed(String(ch)) }
        out += c.flush()
        XCTAssertEqual(out, ["One fine sentence.", "Another one here!"])
    }

    func testFiveSentencesComeOutInOrderWithNoneDropped() {
        var c = SentenceChunker(minLength: 5)
        var out: [String] = []
        for ch in "One is here. Two is here. Three is here. Four is here. Five is here." { out += c.feed(String(ch)) }
        out += c.flush()
        XCTAssertEqual(out.count, 5)
        XCTAssertEqual(out.first, "One is here.")
        XCTAssertEqual(out.last, "Five is here.")
    }
}
