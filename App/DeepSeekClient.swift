import Foundation
import AvatarCore

final class DeepSeekClient {
    private let apiKey: String
    private let model: String
    private let session: URLSession

    init(apiKey: String, model: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    /// Streams reply text deltas. The caller chunks them into sentences and starts
    /// speaking after the first one, instead of waiting for the whole answer.
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: DeepSeekRequest.endpoint)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 60
                    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = DeepSeekRequest.body(model: model, messages: messages)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw AvatarError.network }
                    if http.statusCode == 401 { throw AvatarError.auth("DeepSeek") }
                    guard (200..<300).contains(http.statusCode) else {
                        throw AvatarError.server(http.statusCode, "")
                    }

                    for try await line in bytes.lines {
                        if SSEDecoder.isDone(line) { break }
                        if let delta = SSEDecoder.delta(fromLine: line) {
                            continuation.yield(delta)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func extractFacts(userText: String, assistantText: String) async throws -> [MemoryFact] {
        var request = URLRequest(url: DeepSeekRequest.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = FactExtractionRequest.body(model: model,
                                                      userText: userText,
                                                      assistantText: assistantText)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AvatarError.server((response as? HTTPURLResponse)?.statusCode ?? 0, "")
        }
        // The response is an OpenAI-shaped envelope; the payload is message content.
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { throw MemoryError.invalidJSON }
        return try FactExtractionRequest.parse(Data(content.utf8))
    }

    func compress(turns: [Turn], existingRecap: String?) async throws -> String {
        var prompt = "Summarise this conversation into at most 300 words. Keep names, plans, preferences and open threads; drop small talk.\n\n"
        if let existingRecap { prompt += "Existing summary:\n\(existingRecap)\n\n" }
        prompt += turns.map { "\($0.role): \($0.text)" }.joined(separator: "\n")

        var request = URLRequest(url: DeepSeekRequest.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = DeepSeekRequest.body(model: model,
                                                messages: [ChatMessage(role: "user", content: prompt)],
                                                stream: false,
                                                maxTokens: 500)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AvatarError.server((response as? HTTPURLResponse)?.statusCode ?? 0, "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { throw MemoryError.invalidJSON }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
