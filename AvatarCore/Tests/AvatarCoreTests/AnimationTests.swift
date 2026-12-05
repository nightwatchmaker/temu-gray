import XCTest
import CoreGraphics
@testable import AvatarCore

final class AnimationTests: XCTestCase {
    func testRampProducesRisingEnvelope() {
        let sr = 16000.0
        let samples = (0..<16000).map { Float(Double($0) / 16000.0) }
        let env = Envelope.from(samples: samples, sampleRate: sr)
        XCTAssertEqual(env.count, 25)
        XCTAssertLessThan(env.first!, env.last!)
        XCTAssertEqual(env.max()!, 1.0, accuracy: 0.05)
    }

    func testSilenceIsAllClosed() {
        let env = Envelope.from(samples: Array(repeating: 0, count: 16000), sampleRate: 16000)
        XCTAssertTrue(Envelope.openMask(env).allSatisfy { $0 == false })
    }

    func testHoldOpenBridgesOneSilentWindow() {
        let mask = Envelope.openMask([0, 1, 0, 1, 0, 0, 0, 0], threshold: 0.12, holdWindows: 1)
        XCTAssertEqual(mask, [false, true, true, true, true, false, false, false])
    }

    func testFourFrameMappings() {
        XCTAssertEqual(FrameSelector.frame(eyesOpen: true, mouthOpen: false), .idle)
        XCTAssertEqual(FrameSelector.frame(eyesOpen: false, mouthOpen: false), .blink)
        XCTAssertEqual(FrameSelector.frame(eyesOpen: true, mouthOpen: true), .talk)
        XCTAssertEqual(FrameSelector.frame(eyesOpen: false, mouthOpen: true), .talkBlink)
    }

    func testMissingFramesDegradeToNearestAvailable() {
        XCTAssertEqual(FrameSelector.degrade(.talk, available: ["eyes_open_mouth_closed"]), .idle)
        XCTAssertEqual(FrameSelector.degrade(.blink, available: ["eyes_open_mouth_closed", "eyes_closed_mouth_closed"]), .blink)
        XCTAssertEqual(FrameSelector.degrade(.talkBlink, available: ["eyes_open_mouth_closed", "eyes_open_mouth_open"]), .talk)
    }

    func testSphereSizes() {
        XCTAssertEqual(SphereGeometry.size(for: .talk).width, 0.62, accuracy: 0.0001)
        XCTAssertEqual(SphereGeometry.size(for: .idle).width, 0.55, accuracy: 0.0001)
        XCTAssertEqual(SphereGeometry.size(for: .blink).height,
                       SphereGeometry.size(for: .idle).height * 0.55, accuracy: 0.0001)
    }
}
