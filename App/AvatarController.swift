import SwiftUI
import AudioToolbox
import AvatarCore

enum AvatarState: Equatable {
    case idle
    case listening
    case thinking
    case speaking
    case error(String)
}

@MainActor
final class AvatarController: ObservableObject {

    @Published private(set) var state: AvatarState = .idle
    @Published private(set) var frame: AvatarFrame = .idle
    @Published private(set) var caption: String = ""
    @Published private(set) var lastTranscript: String = ""
    @Published private(set) var lastWakeScore: Double = 0
    @Published private(set) var debugLines: [String] = []

    let settings: Settings
    let art = ArtLoader()

    private let sessionID = UUID().uuidString
    private let player = SpeechPlayer()
    private var mic: MicCapture?
    private var memory: MemoryStore?
    private var busy = false
    private var blinking = false
    private var blinkTimer: Timer?
    private var frameTimer: Timer?
    private var errorReset: Task<Void, Never>?

    static let persona = """
    You are Temu Gray, a small digital creature who lives on an iPad. You talk with \
    the person in front of you out loud, so reply in one to three short sentences of \
    plain spoken English. No markdown, no lists, no emoji, no stage directions, no \
    saying "as an AI". If you do not know something, say so plainly and move on. \
    You have a memory of past conversations and should use it naturally, without \
    reciting it back mechanically.
    """

    init(settings: Settings) {
        self.settings = settings
    }

    var availableFrames: Set<String> { art.available }

    // MARK: - Lifecycle

    func start() {
        guard mic == nil else { return }
        openMemory()

        let capture = MicCapture(config: settings.vadConfig)
        capture.onEvent = { [weak self] event in self?.handle(event) }
        mic = capture
        Task { await capture.start() }

        player.onDrained = { [weak self] in
            guard let self else { return }
            self.mic?.setListening(true)
            if self.state == .speaking || self.state == .thinking { self.state = .idle }
            self.updateFrame()
        }

        scheduleBlink()
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateFrame() }
        }

        if !settings.isConfigured {
            caption = "Add your API keys in settings to wake me up."
        }
        Task { await digestStaleSessions() }
    }

    func stop() {
        mic?.stop()
        mic = nil
        player.stop()
        blinkTimer?.invalidate()
        frameTimer?.invalidate()
    }

    func interrupt() {
        player.stop()
        mic?.setListening(true)
        state = .idle
        updateFrame()
    }

    // MARK: - Microphone events

    private func handle(_ event: MicCapture.Event) {
        switch event {
        case .failed(let message):
            showError(message)
        case .started:
            if !busy, state == .idle { state = .listening }
        case .ended(let samples):
            guard !busy else { return }
            guard samples.count >= 4_000 else {   // < 0.25s
                state = .idle
                return
            }
            Task { await handleUtterance(samples) }
        }
    }

    private func handleUtterance(_ samples: [Float]) async {
        busy = true
        defer { busy = false }
        state = .thinking
        updateFrame()

        guard !settings.elevenLabsKey.isEmpty else {
            showError(AvatarError.missingKey("ElevenLabs").localizedDescription)
            return
        }

        let wav = WAVWriter.pcm16Mono(samples: samples)
        let client = ElevenLabsClient(apiKey: settings.elevenLabsKey)

        do {
            let transcript = try await client.transcribe(wav: wav, keyterms: settings.wakeVariants)
            lastTranscript = transcript
            let match = WakeMatcher.match(transcript: transcript, wakePhrase: settings.wakePhrase)
            lastWakeScore = match.score

            guard match.matched else {
                state = .idle
                return
            }
            guard !match.command.isEmpty else {
                AudioServicesPlaySystemSound(1113)   // short ack
                state = .idle
                return
            }
            try await respond(to: match.command, client: client)
        } catch {
            showError((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    // MARK: - The turn

    private func respond(to command: String, client: ElevenLabsClient) async throws {
        guard let deepSeek = makeDeepSeek() else {
            throw AvatarError.missingKey("DeepSeek")
        }

        caption = ""
        let facts = (try? memory?.recall(command, limit: 8)) ?? []
        let recent = (try? memory?.recentTurns(limit: 40)) ?? []
        let recap = try? memory?.latestSummary(sessionID: sessionID)
        let context = ContextAssembler.assemble(persona: Self.persona,
                                                facts: facts,
                                                turns: recent,
                                                recap: recap,
                                                utterance: command)
        try? memory?.appendTurn(Turn(sessionID: sessionID,
                                     role: "user",
                                     text: command,
                                     ts: Date().timeIntervalSince1970))

        var chunker = SentenceChunker(minLength: 25)
        var previousSentence: String?
        var reply = ""

        for try await delta in deepSeek.stream(messages: context.messages) {
            reply += delta
            caption = reply
            for sentence in chunker.feed(delta) {
                await speak(sentence, previous: &previousSentence, client: client)
            }
        }
        for sentence in chunker.flush() {
            await speak(sentence, previous: &previousSentence, client: client)
        }

        let replyText = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if !replyText.isEmpty {
            try? memory?.appendTurn(Turn(sessionID: sessionID,
                                         role: "assistant",
                                         text: replyText,
                                         ts: Date().timeIntervalSince1970))
        }

        if !player.isSpeaking, state == .speaking || state == .thinking {
            state = .idle
        }
        updateFrame()

        if settings.rememberThings, !replyText.isEmpty {
            Task { await remember(user: command, assistant: replyText, client: deepSeek) }
        }
        await maybeCompress(using: deepSeek)
    }

    private func speak(_ sentence: String,
                       previous: inout String?,
                       client: ElevenLabsClient) async {
        do {
            let audio = try await client.speech(text: sentence,
                                                previousText: previous,
                                                voiceID: settings.voiceID)
            previous = sentence
            mic?.setListening(false)
            player.enqueue(audio)
            if state != .speaking { state = .speaking }
        } catch {
            // One sentence failing must not kill the answer; the caption still has it.
            debugLines.append("tts skipped: \(sentence.prefix(24))")
        }
    }

    // MARK: - Memory

    private func openMemory() {
        guard memory == nil else { return }
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                      in: .userDomainMask,
                                                      appropriateFor: nil,
                                                      create: true) else { return }
        let directory = base.appendingPathComponent("memory", isDirectory: true)
        let secrets = [settings.deepseekKey, settings.elevenLabsKey].filter { $0.count > 8 }
        memory = try? MemoryStore(directory: directory.path, denylist: secrets)
    }

    private func remember(user: String, assistant: String, client: DeepSeekClient) async {
        do {
            let facts = try await client.extractFacts(userText: user, assistantText: assistant)
            for fact in facts { _ = try? memory?.insertFact(fact) }
            try? memory?.pruneIfNeeded(cap: 2_000)
        } catch {
            // Memory is a nice-to-have; never interrupt the conversation for it.
        }
    }

    private func maybeCompress(using client: DeepSeekClient) async {
        guard settings.rememberThings, let memory else { return }
        let recent = (try? memory.recentTurns(limit: 60)) ?? []
        let plan = ContextAssembler.compressionPlan(turns: recent)
        guard !plan.isEmpty else { return }

        let recap = try? memory.latestSummary(sessionID: sessionID)
        guard let summary = try? await client.compress(turns: plan, existingRecap: recap) else { return }
        try? memory.upsertSummary(sessionID: sessionID,
                                  text: summary,
                                  ts: Date().timeIntervalSince1970)
        debugLines.append("compressed \(plan.count) turns")
    }

    private func digestStaleSessions() async {
        guard settings.rememberThings, let memory, let client = makeDeepSeek() else { return }
        guard let session = (try? memory.sessionsNeedingSummary(olderThan: 6 * 3600, minTurns: 10))?.first,
              let turns = try? memory.turns(for: session) else { return }
        guard let summary = try? await client.compress(turns: turns, existingRecap: nil) else { return }
        try? memory.upsertSummary(sessionID: session,
                                  text: summary,
                                  ts: Date().timeIntervalSince1970)
    }

    func memoryFacts() -> [MemoryFact] {
        (try? memory?.allFacts()) ?? []
    }

    func deleteFact(_ fact: MemoryFact) {
        try? memory?.deleteFact(id: fact.id)
        objectWillChange.send()
    }

    func forgetAllMemory() {
        try? memory?.forgetAll()
        objectWillChange.send()
    }

    func exportMemory() -> Data? {
        try? memory?.exportJSON()
    }

    // MARK: - Helpers

    private func makeDeepSeek() -> DeepSeekClient? {
        guard !settings.deepseekKey.isEmpty else { return nil }
        return DeepSeekClient(apiKey: settings.deepseekKey, model: settings.model)
    }

    func reloadArt() {
        art.reload()
        updateFrame()
    }

    /// Settings "Test voice" button. Returns a short note for the UI.
    func testVoice() async -> String {
        guard !settings.elevenLabsKey.isEmpty else { return "Add the ElevenLabs key first." }
        let client = ElevenLabsClient(apiKey: settings.elevenLabsKey)
        do {
            let audio = try await client.speech(text: "Hey. It's Temu Gray. This is what I sound like.",
                                                previousText: nil,
                                                voiceID: settings.voiceID)
            player.enqueue(audio)
            state = .speaking
            return "Speaking a test line."
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }


    private func updateFrame() {
        let target = FrameSelector.frame(eyesOpen: !blinking, mouthOpen: player.mouthOpen)
        if settings.avatarSource == .pngFrames && !art.available.isEmpty {
            frame = FrameSelector.degrade(target, available: art.available)
        } else {
            frame = target
        }
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        let interval = Double.random(in: 2.5...6.5)
        blinkTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.blinking = true
                try? await Task.sleep(nanoseconds: 110_000_000)
                if Double.random(in: 0...1) < 0.15 {
                    self.blinking = false
                    try? await Task.sleep(nanoseconds: 90_000_000)
                    self.blinking = true
                    try? await Task.sleep(nanoseconds: 90_000_000)
                }
                self.blinking = false
                self.scheduleBlink()
            }
        }
    }

    private func showError(_ message: String) {
        state = .error(message)
        errorReset?.cancel()
        errorReset = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self else { return }
            if case .error = self.state { self.state = .idle }
        }
    }
}
