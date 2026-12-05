import Foundation

public enum ElevenLabsSTT {

    public static let endpoint = URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!

    public static func contentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    /// Builds the multipart body by hand so the exact bytes are testable.
    /// `keyterms` biases the recognizer toward the wake phrase, which is the
    /// cheapest accuracy win available for a custom name.
    public static func multipart(boundary: String,
                                 wav: Data,
                                 modelID: String = "scribe_v1",
                                 keyterms: [String]?) -> Data {
        var body = Data()

        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append("\(value)\r\n")
        }

        field("model_id", modelID)

        if let keyterms, !keyterms.isEmpty,
           let encoded = try? JSONSerialization.data(withJSONObject: keyterms),
           let json = String(data: encoded, encoding: .utf8) {
            field("keyterms", json)
        }

        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"utterance.wav\"\r\n")
        body.append("Content-Type: audio/wav\r\n\r\n")
        body.append(wav)
        body.append("\r\n--\(boundary)--\r\n")
        return body
    }

    public static func transcript(fromResponse data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? String
        else { throw MemoryError.invalidJSON }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum ElevenLabsTTS {

    public static let outputFormat = "mp3_44100_128"
    public static let defaultModel = "eleven_flash_v2_5"
    public static let defaultVoiceID = "21m00Tcm4TlvDq8ikWAM"

    public static func url(voiceID: String) -> URL {
        var components = URLComponents(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voiceID)/stream")!
        components.queryItems = [URLQueryItem(name: "output_format", value: outputFormat)]
        return components.url!
    }

    public static func body(text: String,
                            modelID: String = defaultModel,
                            previousText: String? = nil) -> Data {
        var payload: [String: Any] = [
            "text": text,
            "model_id": modelID
        ]
        if let previousText, !previousText.isEmpty {
            payload["previous_text"] = previousText
        }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }
}

/// ElevenLabs rejects unsupported parameters with 400/422. On the owner's plan
/// something like `keyterms` may not exist, so the app drops that one parameter
/// once and remembers it — better than failing the whole turn on a paid-tier detail.
public enum ParameterDegrade {

    public static func shouldDrop(statusCode: Int, responseBody: String, parameter: String) -> Bool {
        guard (400...422).contains(statusCode) else { return false }
        return responseBody.lowercased().contains(parameter.lowercased())
    }

    public static func isAuthFailure(statusCode: Int) -> Bool {
        statusCode == 401
    }
}

extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}
