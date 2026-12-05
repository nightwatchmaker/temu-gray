import XCTest
@testable import AvatarCore

final class ElevenLabsTests: XCTestCase {
    func testMultipartContainsFileAndModelAndKeyterms() {
        let data = ElevenLabsSTT.multipart(boundary: "BOUND", wav: Data([0x52, 0x49, 0x46, 0x46]), modelID: "scribe_v1", keyterms: ["hey temu gray", "temu gray"])
        let s = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(s.contains("--BOUND"))
        XCTAssertTrue(s.contains(#"name="model_id""#))
        XCTAssertTrue(s.contains("scribe_v1"))
        XCTAssertTrue(s.contains(#"name="file"; filename="utterance.wav""#))
        XCTAssertTrue(s.contains("hey temu gray"))
        XCTAssertTrue(s.hasSuffix("--BOUND--\r\n"))
    }

    func testMultipartOmitsKeytermsWhenNil() {
        let s = String(decoding: ElevenLabsSTT.multipart(boundary: "B", wav: Data([0]), modelID: "scribe_v1", keyterms: nil), as: UTF8.self)
        XCTAssertFalse(s.contains("keyterms"))
    }

    func testTranscriptParsing() throws {
        XCTAssertEqual(try ElevenLabsSTT.transcript(fromResponse: Data(#"{"text":"hey temu gray hi"}"#.utf8)), "hey temu gray hi")
        XCTAssertThrowsError(try ElevenLabsSTT.transcript(fromResponse: Data("{}".utf8)))
    }

    func testTTSBodyMatchesSpec() throws {
        let obj = try JSONSerialization.jsonObject(with: ElevenLabsTTS.body(text: "Hello there.", previousText: "Hi.")) as! [String: Any]
        XCTAssertEqual(obj["text"] as? String, "Hello there.")
        XCTAssertEqual(obj["model_id"] as? String, "eleven_flash_v2_5")
        XCTAssertEqual(obj["previous_text"] as? String, "Hi.")
        XCTAssertEqual(ElevenLabsTTS.outputFormat, "mp3_44100_128")
        XCTAssertTrue(ElevenLabsTTS.url(voiceID: "abc").absoluteString.contains("output_format=mp3_44100_128"))
    }

    func testDegradeOnlyOnParameterErrors() {
        XCTAssertTrue(ParameterDegrade.shouldDrop(statusCode: 422, responseBody: #"{"detail":[{"loc":["body","keyterms"],"msg":"extra fields not permitted"}]}"#, parameter: "keyterms"))
        XCTAssertFalse(ParameterDegrade.shouldDrop(statusCode: 401, responseBody: "unauthorized", parameter: "keyterms"))
        XCTAssertFalse(ParameterDegrade.shouldDrop(statusCode: 500, responseBody: "boom", parameter: "keyterms"))
        XCTAssertTrue(ParameterDegrade.isAuthFailure(statusCode: 401))
    }
}
