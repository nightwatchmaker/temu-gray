import AVFoundation
import QuartzCore
import AvatarCore

/// Plays TTS clips in order and reports mouth state.
///
/// The mouth is driven by the audio that is actually playing: a precomputed
/// envelope indexed by `currentTime` when the clip decodes, and live metering as a
/// fallback when it does not. Either way it cannot drift out of sync, because both
/// are measured against playback position.
@MainActor
final class SpeechPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {

    @Published private(set) var mouthOpen = false
    @Published private(set) var isSpeaking = false

    var onDrained: (() -> Void)?

    private var queue: [Data] = []
    private var player: AVAudioPlayer?
    private var displayLink: CADisplayLink?
    private var mask: [Bool] = []
    private var lastOpenAt: CFTimeInterval = 0

    func enqueue(_ mp3: Data) {
        queue.append(mp3)
        if player == nil { playNext() }
    }

    func stop() {
        queue.removeAll()
        player?.stop()
        player = nil
        mask = []
        stopTicking()
        if mouthOpen { mouthOpen = false }
        if isSpeaking { isSpeaking = false }
    }

    func speakNow(_ text: String, voice: String, client: ElevenLabsClient) async {
        // Used by the settings "test voice" button.
        do {
            let data = try await client.speech(text: text, previousText: nil, voiceID: voice)
            enqueue(data)
        } catch {
            // Nothing to say; the caller surfaces its own error.
        }
    }

    private func playNext() {
        guard !queue.isEmpty else {
            stopTicking()
            isSpeaking = false
            if mouthOpen { mouthOpen = false }
            onDrained?()
            return
        }

        let data = queue.removeFirst()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tts-\(UUID().uuidString).mp3")

        do {
            try data.write(to: url)
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.delegate = self
            audio.isMeteringEnabled = true
            audio.prepareToPlay()
            guard audio.play() else { throw AvatarError.audio("playback refused") }
            player = audio
            mask = Self.envelopeMask(for: url)
            isSpeaking = true
            startTicking()
        } catch {
            try? FileManager.default.removeItem(at: url)
            playNext()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.playNext()
        }
    }

    // MARK: - Mouth

    private func startTicking() {
        stopTicking()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick() {
        guard let player else { return }
        let now = CACurrentMediaTime()
        var open = false

        if !mask.isEmpty {
            let index = Int(player.currentTime / 0.04)
            if index >= 0 && index < mask.count { open = mask[index] }
        } else {
            player.updateMeters()
            let decibels = player.averagePower(forChannel: 0)   // -160...0
            let level = pow(10.0, Double(decibels) / 20.0)
            open = level > 0.02
        }

        if open { lastOpenAt = now }
        let held = open || (now - lastOpenAt) < 0.06
        if held != mouthOpen { mouthOpen = held }
    }

    static func envelopeMask(for url: URL) -> [Bool] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let maxFrames: AVAudioFramePosition = 44_100 * 30
        let frames = AVAudioFrameCount(min(file.length, maxFrames))
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
        else { return [] }
        guard (try? file.read(into: buffer)) != nil, let channel = buffer.floatChannelData?[0] else { return [] }
        let samples = Array(UnsafeBufferPointer<Float>(start: channel, count: Int(buffer.frameLength)))
        let envelope = Envelope.from(samples: samples, sampleRate: file.processingFormat.sampleRate)
        return Envelope.openMask(envelope)
    }
}
