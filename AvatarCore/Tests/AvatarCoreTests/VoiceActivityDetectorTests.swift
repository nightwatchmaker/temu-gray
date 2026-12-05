import XCTest
@testable import AvatarCore

final class VoiceActivityDetectorTests: XCTestCase {
    private func silence(_ n: Int, amp: Float = 0.001) -> [[Float]] {
        Array(repeating: Array(repeating: amp, count: 320), count: n)
    }
    private func tone(_ n: Int, amp: Float = 0.3) -> [[Float]] {
        Array(repeating: (0..<320).map { sinf(Float($0) * 0.2) * amp }, count: n)
    }

    func testStartsAfterThreeSpeechFrames() {
        let vad = VoiceActivityDetector(config: VADConfig())
        _ = silence(20).map(vad.process)
        XCTAssertEqual(vad.process(frame: tone(1)[0]), .none)
        XCTAssertEqual(vad.process(frame: tone(1)[0]), .none)
        XCTAssertEqual(vad.process(frame: tone(1)[0]), .speechStarted)
        XCTAssertTrue(vad.isInSpeech)
    }

    func testEndsAfterSilenceWindow() {
        let vad = VoiceActivityDetector(config: VADConfig())
        _ = silence(20).map(vad.process)
        _ = tone(40).map(vad.process)
        var events: [VADEvent] = []
        for f in silence(40) { events.append(vad.process(frame: f)) }
        XCTAssertEqual(events.filter { $0 == .speechEnded }.count, 1)
        XCTAssertFalse(vad.isInSpeech)
    }

    func testShortBlipIsDiscarded() {
        let vad = VoiceActivityDetector(config: VADConfig())
        _ = silence(10).map(vad.process)
        var events: [VADEvent] = []
        for f in tone(8) + silence(40) { events.append(vad.process(frame: f)) }
        XCTAssertEqual(events.filter { $0 == .speechEnded }.count, 0, "a 160ms blip must not become an utterance")
    }

    func testNoiseFloorAdaptsToContinuousHum() {
        let vad = VoiceActivityDetector(config: VADConfig())
        _ = silence(400, amp: 0.05).map(vad.process)
        XCTAssertLessThan(abs(vad.noiseFloor - 0.05), 0.01)
        XCTAssertFalse(vad.isInSpeech, "a steady hum must not be treated as speech")
    }

    func testMaxUtteranceForceEnds() {
        var cfg = VADConfig(); cfg.maxUtterance = 1.0
        let vad = VoiceActivityDetector(config: cfg)
        _ = silence(20).map(vad.process)
        var events: [VADEvent] = []
        for f in tone(60) { events.append(vad.process(frame: f)) }   // 1.2s of speech
        XCTAssertEqual(events.last(where: { $0 != .none }), .speechEnded)
    }

    func testSilenceProducesNoEvents() {
        let vad = VoiceActivityDetector(config: VADConfig())
        XCTAssertTrue(silence(50).map(vad.process).allSatisfy { $0 == .none })
    }
}
