import Foundation

/// Tunables for the voice activity detector. Exposed as one struct so the
/// settings screen can nudge sensitivity without a rebuild, and so tests can
/// state the exact numbers they rely on.
public struct VADConfig: Equatable {
    public var sampleRate: Double
    public var frameDuration: Double
    public var startFactor: Float
    public var endFactor: Float
    public var startFrames: Int
    public var endSilence: Double
    public var minUtterance: Double
    public var maxUtterance: Double
    public var noiseFloorAlpha: Float
    public var warmupFrames: Int
    public var cooldownAfterMax: Double

    public init(sampleRate: Double = 16_000,
                frameDuration: Double = 0.02,
                startFactor: Float = 2.5,
                endFactor: Float = 1.6,
                startFrames: Int = 3,
                endSilence: Double = 0.7,
                minUtterance: Double = 0.25,
                maxUtterance: Double = 15.0,
                noiseFloorAlpha: Float = 0.995,
                warmupFrames: Int = 10,
                cooldownAfterMax: Double = 0.3) {
        self.sampleRate = sampleRate
        self.frameDuration = frameDuration
        self.startFactor = startFactor
        self.endFactor = endFactor
        self.startFrames = max(1, startFrames)
        self.endSilence = endSilence
        self.minUtterance = minUtterance
        self.maxUtterance = maxUtterance
        self.noiseFloorAlpha = noiseFloorAlpha
        self.warmupFrames = max(0, warmupFrames)
        self.cooldownAfterMax = cooldownAfterMax
    }
}

public enum VADEvent: Equatable {
    case none
    case speechStarted
    case speechEnded
}

/// Energy-based endpointer with an adaptive noise floor.
///
/// Deliberately simple and pure: it sees 20ms float frames and answers with
/// start/end events, which makes the whole listening behaviour testable on a
/// Linux box without a microphone.
public final class VoiceActivityDetector {
    public let config: VADConfig
    public private(set) var noiseFloor: Float = 0.002
    public private(set) var isInSpeech = false

    private var frameIndex = 0
    private var consecutiveAbove = 0
    private var voicedFrames = 0
    private var silentFrames = 0
    private var cooldownFrames = 0
    private var lastUtteranceVoiced = 0

    public init(config: VADConfig = VADConfig()) {
        self.config = config
    }

    /// Duration of the utterance just finished (or in progress), in seconds.
    public var speechDuration: Double { Double(voicedFrames) * config.frameDuration }

    public func process(frame: [Float]) -> VADEvent {
        frameIndex += 1
        let rms = Self.rms(frame)
        let floor = max(noiseFloor, 1e-5)

        if cooldownFrames > 0 {
            cooldownFrames -= 1
            if !isInSpeech { adapt(rms, alpha: config.noiseFloorAlpha) }
            return .none
        }

        guard !isInSpeech else { return processWhileSpeaking(rms: rms, floor: floor) }

        if frameIndex <= config.warmupFrames {
            // Learn the room before we start judging it.
            adapt(rms, alpha: 0.8)
            return .none
        }

        if rms > floor * config.startFactor {
            consecutiveAbove += 1
            if consecutiveAbove >= config.startFrames {
                isInSpeech = true
                voicedFrames = consecutiveAbove
                silentFrames = 0
                return .speechStarted
            }
        } else {
            consecutiveAbove = 0
            adapt(rms, alpha: config.noiseFloorAlpha)
        }
        return .none
    }

    private func processWhileSpeaking(rms: Float, floor: Float) -> VADEvent {
        if rms > floor * config.endFactor {
            voicedFrames += 1
            silentFrames = 0
        } else {
            silentFrames += 1
        }

        let voiced = Double(voicedFrames) * config.frameDuration
        let silent = Double(silentFrames) * config.frameDuration

        if voiced >= config.maxUtterance {
            lastUtteranceVoiced = voicedFrames
            resetSpeech()
            cooldownFrames = max(0, Int((config.cooldownAfterMax / config.frameDuration).rounded()))
            return voiced >= config.minUtterance ? .speechEnded : .none
        }

        if silent >= config.endSilence {
            let wasLongEnough = voiced >= config.minUtterance
            lastUtteranceVoiced = voicedFrames
            resetSpeech()
            return wasLongEnough ? .speechEnded : .none
        }

        return .none
    }

    private func resetSpeech() {
        isInSpeech = false
        consecutiveAbove = 0
        voicedFrames = 0
        silentFrames = 0
    }

    private func adapt(_ rms: Float, alpha: Float) {
        noiseFloor = alpha * noiseFloor + (1 - alpha) * rms
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }
}
