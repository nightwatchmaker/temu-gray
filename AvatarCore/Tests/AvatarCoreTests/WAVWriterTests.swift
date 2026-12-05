import XCTest
@testable import AvatarCore

final class WAVWriterTests: XCTestCase {
    func testHeaderShape() {
        let data = WAVWriter.pcm16Mono(samples: [0, 0.5, -0.5], sampleRate: 16000)
        XCTAssertEqual(data.count, 44 + 6)
        XCTAssertEqual(String(data: data[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: data[12..<16], encoding: .ascii), "fmt ")
        XCTAssertEqual(String(data: data[36..<40], encoding: .ascii), "data")

        let riffSize = data[4..<8].withUnsafeBytes { $0.load(as: UInt32.self) }
        XCTAssertEqual(UInt32(littleEndian: riffSize), UInt32(36 + 6))

        let channels = data[22..<24].withUnsafeBytes { $0.load(as: UInt16.self) }
        XCTAssertEqual(UInt16(littleEndian: channels), 1)

        let rate = data[24..<28].withUnsafeBytes { $0.load(as: UInt32.self) }
        XCTAssertEqual(UInt32(littleEndian: rate), 16000)

        let bits = data[34..<36].withUnsafeBytes { $0.load(as: UInt16.self) }
        XCTAssertEqual(UInt16(littleEndian: bits), 16)
    }

    func testSampleScaling() {
        let data = WAVWriter.pcm16Mono(samples: [1.0, -1.0, 0.0], sampleRate: 16000)
        let samples = data[44...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        XCTAssertEqual(samples[0], 32767)
        XCTAssertEqual(samples[1], -32767)
        XCTAssertEqual(samples[2], 0)
    }

    func testEmptyStillHasHeader() {
        let data = WAVWriter.pcm16Mono(samples: [], sampleRate: 16000)
        XCTAssertEqual(data.count, 44)
    }
}
