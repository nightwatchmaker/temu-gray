import AVFoundation
import AvatarCore

/// Microphone capture with endpointing. All VAD state lives on a private serial
/// queue, so the audio tap never touches main-actor state directly.
final class MicCapture {

    enum Event {
        case started
        case ended([Float])
        case failed(String)
    }

    var onEvent: ((Event) -> Void)?

    private let engine = AVAudioEngine()
    private let vad: VoiceActivityDetector
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                             sampleRate: 16_000,
                                             channels: 1,
                                             interleaved: false)!
    private let processQueue = DispatchQueue(label: "temugray.mic.process")

    private var converter: AVAudioConverter?
    private var pending: [Float] = []
    private var preRoll: [[Float]] = []
    private var captured: [Float] = []
    private var isRunning = false
    private var listening = true

    private let frameSamples = 320          // 20ms at 16kHz
    private let preRollFrames = 10          // 200ms of lead-in so the first word is not clipped
    private let maxCaptured = 16_000 * 15

    init(config: VADConfig) {
        vad = VoiceActivityDetector(config: config)
    }

    func start() async {
        guard !isRunning else { return }

        let granted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard granted else {
            emit(.failed(AvatarError.microphoneBlocked.errorDescription ?? "Microphone blocked"))
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,
                                    mode: .spokenAudio,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            let input = engine.inputNode
            let inputFormat = input.inputFormat(forBus: 0)
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)

            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let self, let samples = self.convert(buffer), !samples.isEmpty else { return }
                self.processQueue.async { self.consume(samples) }
            }

            engine.prepare()
            try engine.start()
            isRunning = true
        } catch {
            emit(.failed("Audio engine failed to start: \(error.localizedDescription)"))
        }
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }

    /// Suspends endpointing without tearing the engine down. Used while the avatar
    /// is speaking so it cannot hear itself and wake up on its own voice.
    func setListening(_ listening: Bool) {
        processQueue.async {
            self.listening = listening
            if !listening {
                self.pending.removeAll()
                self.captured.removeAll()
                self.preRoll.removeAll()
            }
        }
    }

    // MARK: - Audio thread

    private func convert(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 8192)
        else { return nil }

        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let channel = output.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer<Float>(start: channel, count: Int(output.frameLength)))
    }

    // MARK: - Processing queue

    private func consume(_ samples: [Float]) {
        guard listening else { return }
        pending.append(contentsOf: samples)

        while pending.count >= frameSamples {
            let frame = Array(pending.prefix(frameSamples))
            pending.removeFirst(frameSamples)
            step(frame: frame)
        }
    }

    private func step(frame: [Float]) {
        let event = vad.process(frame: frame)

        switch event {
        case .speechStarted:
            captured = preRoll.flatMap { $0 }
            captured.append(contentsOf: frame)
            preRoll.removeAll()
            emit(.started)

        case .speechEnded:
            captured.append(contentsOf: frame)
            let samples = captured
            captured.removeAll()
            emit(.ended(samples))

        case .none:
            if vad.isInSpeech {
                if captured.count + frame.count <= maxCaptured {
                    captured.append(contentsOf: frame)
                }
            } else {
                preRoll.append(frame)
                if preRoll.count > preRollFrames { preRoll.removeFirst() }
            }
        }
    }

    private func emit(_ event: Event) {
        let callback = onEvent
        DispatchQueue.main.async { callback?(event) }
    }
}
