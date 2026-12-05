import Foundation

public struct Turn: Codable, Equatable, Identifiable {
    public let sessionID: String
    public let role: String
    public let text: String
    public let ts: Double

    public var id: String { "\(sessionID)-\(ts)-\(role)" }

    public init(sessionID: String, role: String, text: String, ts: Double) {
        self.sessionID = sessionID
        self.role = role
        self.text = text
        self.ts = ts
    }
}

public struct MemoryFact: Codable, Equatable {
    public var id: Int64
    public var text: String
    public var kind: String
    public var importance: Double
    public var created: Double
    public var lastUsed: Double
    public var usedCount: Int

    public init(id: Int64, text: String, kind: String, importance: Double,
                created: Double, lastUsed: Double, usedCount: Int) {
        self.id = id
        self.text = text
        self.kind = kind
        self.importance = importance
        self.created = created
        self.lastUsed = lastUsed
        self.usedCount = usedCount
    }
}

public struct MemorySummary: Codable, Equatable {
    public var sessionID: String
    public var text: String
    public var ts: Double

    public init(sessionID: String, text: String, ts: Double) {
        self.sessionID = sessionID
        self.text = text
        self.ts = ts
    }
}

public enum MemoryError: Error, Equatable {
    case invalidJSON
    case credentialsRejected
    case storageIO(String)
}
