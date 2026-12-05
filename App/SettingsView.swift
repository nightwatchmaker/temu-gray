import SwiftUI
import AvatarCore

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var controller: AvatarController
    @Environment(\.dismiss) private var dismiss

    @State private var testNote = ""
    @State private var voices: [(id: String, name: String)] = []
    @State private var voiceNote = ""
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            Form {
                Section("API keys") {
                    LabeledContent("DeepSeek API key") {
                        SecureField("sk-…", text: $settings.deepseekKey)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    LabeledContent("ElevenLabs API key") {
                        SecureField("sk_…", text: $settings.elevenLabsKey)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    LabeledContent("Stored in",
                                   value: KeyStore.shared.backend == .keychain ? "Keychain" : "Protected file")
                }

                Section("Conversation") {
                    TextField("Wake phrase", text: $settings.wakePhrase)
                    TextField("DeepSeek model", text: $settings.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    LabeledContent("Voice ID") {
                        TextField("Voice ID", text: $settings.voiceID)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Button("Load voices from my account") {
                        Task {
                            voiceNote = "Loading…"
                            do {
                                let client = ElevenLabsClient(apiKey: settings.elevenLabsKey)
                                let loaded = try await client.voices()
                                voices = loaded
                                voiceNote = loaded.isEmpty ? "No voices came back." : "Pick one below."
                            } catch {
                                voiceNote = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                            }
                        }
                    }
                    if !voices.isEmpty {
                        Picker("Pick a voice", selection: $settings.voiceID) {
                            ForEach(voices, id: \.id) { voice in
                                Text(voice.name).tag(voice.id)
                            }
                        }
                    }
                    if !voiceNote.isEmpty {
                        Text(voiceNote).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Test voice") {
                        Task { testNote = await controller.testVoice() }
                    }
                    if !testNote.isEmpty {
                        Text(testNote).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section("Listening") {
                    HStack {
                        Text("Sensitivity")
                        Slider(value: $settings.vadStartFactor, in: 1.8...4.0)
                        Text(String(format: "%.1f", settings.vadStartFactor)).monospacedDigit()
                    }
                    Text("Lower triggers on quieter speech; higher ignores more background noise.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Avatar") {
                    Picker("Source", selection: $settings.avatarSource) {
                        Text("Debug spheres").tag(AvatarSource.spheres)
                        Text("PNG frames").tag(AvatarSource.pngFrames)
                    }
                    Button("Reload art from disk") { controller.reloadArt() }
                    if !controller.art.missing.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Missing frames").font(.footnote.weight(.semibold))
                            Text(controller.art.missing.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Searched").font(.footnote.weight(.semibold))
                        Text(controller.art.searched.joined(separator: "\n"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Memory") {
                    Toggle("Remember things", isOn: $settings.rememberThings)
                    NavigationLink("Stored facts") {
                        MemoryView(controller: controller)
                    }
                    Button("Prepare memory export") {
                        if let data = controller.exportMemory() {
                            let url = FileManager.default.temporaryDirectory
                                .appendingPathComponent("temu-gray-memory.json")
                            try? data.write(to: url, options: .atomic)
                            exportURL = url
                        }
                    }
                    if let exportURL {
                        ShareLink(item: exportURL) { Text("Share memory export") }
                    }
                    Button("Forget everything", role: .destructive) {
                        controller.forgetAllMemory()
                        exportURL = nil
                    }
                }
            }
            .navigationTitle("Temu Gray")
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
    }
}
