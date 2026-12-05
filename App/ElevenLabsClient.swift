import Foundation
import AvatarCore

enum AvatarError: LocalizedError {
    case missingKey(String)
    case auth(String)
    case server(Int, String)
    case network
    case microphoneBlocked
    case audio(String)

    var errorDescription: String? {
        switch self {
        case .missingKey(let name): return "No \(name) key yet — open settings."
        case .auth(let name): return "\(name) rejected the key. Check settings."
        case .server(let code, _): return "Server said \(code). Try again."
        case .network: return "Can't reach the network."
        case .microphoneBlocked: return "Mic blocked. Settings ▸ Privacy ▸ Microphone."
        case .audio(let message): return message
        }
    }
}

final class ElevenLabsClient {
    private let apiKey: String
    private let session: URLSession
    private var keytermsSupported = true

    init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    func transcribe(wav: Data, keyterms: [String]) async throws -> String {
        try await transcribe(wav: wav, keyterms: keyterms, allowKeyterms: keytermsSupported)
    }

    func speech(text: String, previousText: String?, voiceID: String) async throws -> Data {
        var request = URLRequest(url: ElevenLabsTTS.url(voiceID: voiceID))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = ElevenLabsTTS.body(text: text, previousText: previousText)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AvatarError.network }
        if ParameterDegrade.isAuthFailure(statusCode: http.statusCode) {
            throw AvatarError.auth("ElevenLabs")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AvatarError.server(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    func voices() async throws -> [(id: String, name: String)] {
        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/voices")!)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AvatarError.server((response as? HTTPURLResponse)?.statusCode ?? 0, "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["voices"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["voice_id"] as? String else { return nil }
            return (id, item["name"] as? String ?? id)
        }
    }

    private func transcribe(wav: Data, keyterms: [String], allowKeyterms: Bool) async throws -> String {
        var request = URLRequest(url: ElevenLabsSTT.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue(ElevenLabsSTT.contentType(boundary: boundary), forHTTPHeaderField: "Content-Type")
        request.httpBody = ElevenLabsSTT.multipart(boundary: boundary,
                                                   wav: wav,
                                                   keyterms: allowKeyterms ? keyterms : nil)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AvatarError.network }
        if ParameterDegrade.isAuthFailure(statusCode: http.statusCode) {
            throw AvatarError.auth("ElevenLabs")
        }
        if allowKeyterms,
           ParameterDegrade.shouldDrop(statusCode: http.statusCode,
                                       responseBody: String(decoding: data, as: UTF8.self),
                                       parameter: "keyterms") {
            keytermsSupported = false
            return try await transcribe(wav: wav, keyterms: keyterms, allowKeyterms: false)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AvatarError.server(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return try ElevenLabsSTT.transcript(fromResponse: data)
    }
}
