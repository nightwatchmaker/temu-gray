import XCTest
@testable import AvatarCore

final class WakeMatcherTests: XCTestCase {
    func testExactPhraseMidSentence() {
        let m = WakeMatcher.match(transcript: "Hey Temu Gray, what's the weather?", wakePhrase: "hey temu gray")
        XCTAssertTrue(m.matched)
        XCTAssertEqual(m.command, "what's the weather?")
        XCTAssertEqual(m.score, 1.0, accuracy: 0.001)
    }

    func testPhraseOnlyIsMatchedWithEmptyCommand() {
        let m = WakeMatcher.match(transcript: "temu gray", wakePhrase: "hey temu gray")
        XCTAssertTrue(m.matched)
        XCTAssertEqual(m.command, "")
    }

    func testTranscriptionDriftStillMatches() {
        XCTAssertTrue(WakeMatcher.match(transcript: "hey temu grey, hello", wakePhrase: "hey temu gray").matched)
        XCTAssertTrue(WakeMatcher.match(transcript: "team a gray hello there", wakePhrase: "hey temu gray").matched)
    }

    func testUnrelatedSentenceDoesNotMatch() {
        let m = WakeMatcher.match(transcript: "the sky is gray today", wakePhrase: "hey temu gray")
        XCTAssertFalse(m.matched)
    }

    func testPunctuationAndCaseAreNormalized() {
        XCTAssertEqual(WakeMatcher.normalize("  Hey, TEMU   gray!! "), "hey temu gray")
        XCTAssertEqual(WakeMatcher.tokens("Hey, temu gray!"), ["hey", "temu", "gray"])
    }

    func testEmptyTranscriptDoesNotMatch() {
        XCTAssertFalse(WakeMatcher.match(transcript: "   ", wakePhrase: "hey temu gray").matched)
    }
}
