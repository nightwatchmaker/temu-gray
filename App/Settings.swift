import Foundation
import AvatarCore

enum AvatarSource: String, CaseIterable {
    case spheres
    case pngFrames
}

@MainActor
final class Settings: ObservableObject {

    @Published var deepseekKey: String {
        didSet { KeyStore.shared.save(deepseekKey, for: .deepseek) }
    }
    @Published var elevenLabsKey: String {
        didSet { KeyStore.shared.save(elevenLabsKey, for: .elevenLabs) }
    }
    @Published var model: String {
        didSet { defaults.set(model, forKey: "model") }
    }
    @Published var voiceID: String {
        didSet { defaults.set(voiceID, forKey: "voiceID") }
    }
    @Published var wakePhrase: String {
        didSet { defaults.set(wakePhrase, forKey: "wakePhrase") }
    }
    @Published var rememberThings: Bool {
        didSet { defaults.set(rememberThings, forKey: "rememberThings") }
    }
    @Published var avatarSource: AvatarSource {
        didSet { defaults.set(avatarSource.rawValue, forKey: "avatarSource") }
    }
    @Published var vadStartFactor: Double {
        didSet { defaults.set(vadStartFactor, forKey: "vadStartFactor") }
    }

    private let defaults = UserDefaults.standard

    init() {
        deepseekKey = KeyStore.shared.load(.deepseek) ?? ""
        elevenLabsKey = KeyStore.shared.load(.elevenLabs) ?? ""
        model = defaults.string(forKey: "model") ?? "deepseek-flash"
        voiceID = defaults.string(forKey: "voiceID") ?? ElevenLabsTTS.defaultVoiceID
        wakePhrase = defaults.string(forKey: "wakePhrase") ?? "hey temu gray"
        rememberThings = defaults.object(forKey: "rememberThings") as? Bool ?? true
        avatarSource = AvatarSource(rawValue: defaults.string(forKey: "avatarSource") ?? "") ?? .spheres
        vadStartFactor = defaults.object(forKey: "vadStartFactor") as? Double ?? 2.5
    }

    var isConfigured: Bool {
        !deepseekKey.isEmpty && !elevenLabsKey.isEmpty
    }

    var vadConfig: VADConfig {
        VADConfig(startFactor: Float(vadStartFactor))
    }

    /// Both the full phrase and the version without its greeting, so
    /// "temu gray" works when the default is "hey temu gray".
    var wakeVariants: [String] {
        let words = Self.words(wakePhrase)
        var variants = [wakePhrase]
        if words.count > 2 { variants.append(words.dropFirst().joined(separator: " ")) }
        return variants
    }

    private static func words(_ text: String) -> [String] {
        WakeMatcher.tokens(text)
    }
}
