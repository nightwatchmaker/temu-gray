import Foundation

public struct ChatMessage: Codable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct PromptBudget: Equatable {
    public var maxInputTokens: Int
    public var verbatimTurns: Int
    public var recallFacts: Int

    public init(maxInputTokens: Int = 8_000, verbatimTurns: Int = 12, recallFacts: Int = 8) {
        self.maxInputTokens = maxInputTokens
        self.verbatimTurns = verbatimTurns
        self.recallFacts = recallFacts
    }
}

public struct AssembledContext: Equatable {
    public let messages: [ChatMessage]
    public let recapUsed: Bool
    public let estimatedTokens: Int

    public init(messages: [ChatMessage], recapUsed: Bool, estimatedTokens: Int) {
        self.messages = messages
        self.recapUsed = recapUsed
        self.estimatedTokens = estimatedTokens
    }
}

/// Builds the prompt in the shape the spec pins:
///
///     [ persona + pinned facts ]  stable, cache-friendly prefix
///     [ rolling recap          ]  older turns, already compressed
///     [ last N turns verbatim  ]
///     [ new utterance          ]
public enum ContextAssembler {

    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return Int((Double(text.count) / 4.0).rounded(.up))
    }

    public static func assemble(persona: String,
                                facts: [MemoryFact],
                                turns: [Turn],
                                recap: String?,
                                utterance: String,
                                budget: PromptBudget = PromptBudget()) -> AssembledContext {
        var messages: [ChatMessage] = []

        var system = persona
        let recalled = facts.prefix(max(0, budget.recallFacts))
        if !recalled.isEmpty {
            system += "\n\nWhat you remember about them:\n"
            system += recalled.map { "- \($0.text)" }.joined(separator: "\n")
        }
        messages.append(ChatMessage(role: "system", content: system))

        let hasRecap = (recap?.isEmpty == false)
        if let recap, hasRecap {
            messages.append(ChatMessage(role: "system", content: "Summary of earlier conversation: \(recap)"))
        }

        let window = turns.suffix(max(0, budget.verbatimTurns))
        messages.append(contentsOf: window.map { ChatMessage(role: $0.role, content: $0.text) })

        messages.append(ChatMessage(role: "user", content: utterance))

        let tokens = messages.reduce(0) { $0 + estimateTokens($1.content) }
        return AssembledContext(messages: messages, recapUsed: hasRecap, estimatedTokens: tokens)
    }

    /// The turns that should be folded into the recap before the next request.
    /// Empty means "under budget, send the window as-is".
    public static func compressionPlan(turns: [Turn], budget: PromptBudget = PromptBudget()) -> [Turn] {
        guard turns.count > budget.verbatimTurns else { return [] }

        let tail = turns.suffix(budget.verbatimTurns)
        let tailTokens = tail.reduce(0) { $0 + estimateTokens($1.text) }
        // 500 tokens of headroom for persona, facts and the reply.
        guard tailTokens + 500 > budget.maxInputTokens else { return [] }

        let excess = turns.count - budget.verbatimTurns
        let take = max(1, min(excess, turns.count / 2))
        return Array(turns.prefix(take))
    }
}
