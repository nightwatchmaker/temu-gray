import Foundation

/// DeepSeek request bodies and the streaming decoder. Kept free of URLSession so
/// the exact JSON we send and the exact SSE lines we accept are unit-tested.
public enum DeepSeekRequest {

    public static let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    public static func body(model: String = "deepseek-flash",
                            messages: [ChatMessage],
                            stream: Bool = true,
                            maxTokens: Int? = nil) -> Data {
        var payload: [String: Any] = [
            "model": model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "stream": stream,
            // Thinking mode adds seconds of silence before the first spoken word.
            "thinking": ["type": "disabled"]
        ]
        if let maxTokens { payload["max_tokens"] = maxTokens }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }
}

public enum SSEDecoder {

    /// Returns the content delta for one SSE line, or nil for keep-alives,
    /// empty deltas, and reasoning-only deltas.
    public static func delta(fromLine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return nil }
        let json = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard json != "[DONE]", let data = json.data(using: .utf8) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String,
              !content.isEmpty
        else { return nil }
        return content
    }

    public static func isDone(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == "data: [DONE]"
    }
}

/// The cheap second call that turns a finished exchange into durable facts.
public enum FactExtractionRequest {

    public static let systemPrompt = """
    You extract durable facts worth remembering about the person from a conversation.
    Return ONLY a JSON object shaped like:
    {"facts":[{"text":"...","kind":"person|preference|event|fact","importance":0.0}]}
    Rules: one short sentence per fact, third person, no duplicates, no small talk,
    never store credentials, API keys, passwords or anything secret. If nothing is
    worth remembering return {"facts":[]}.
    """

    public static func body(model: String = "deepseek-flash",
                            userText: String,
                            assistantText: String) -> Data {
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": "Person said: \(userText)\nAssistant replied: \(assistantText)"]
            ],
            "stream": false,
            "max_tokens": 400,
            "response_format": ["type": "json_object"],
            "thinking": ["type": "disabled"]
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    private struct Response: Decodable {
        struct Fact: Decodable {
            let text: String
            let kind: String?
            let importance: Double?
        }
        let facts: [Fact]
    }

    public static func parse(_ data: Data) throws -> [MemoryFact] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw MemoryError.invalidJSON
        }
        return response.facts.compactMap { fact in
            let text = fact.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return MemoryFact(id: 0,
                              text: text,
                              kind: fact.kind ?? "fact",
                              importance: min(max(fact.importance ?? 0.5, 0), 1),
                              created: 0, lastUsed: 0, usedCount: 0)
        }
    }
}
