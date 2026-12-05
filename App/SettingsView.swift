import SwiftUI
import AvatarCore

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var controller: AvatarController
    @Environment(\.dismiss) private var dismiss

    @State private var testNote = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("API keys") {
                    SecureField("DeepSeek API key", text: $settings.deepseekKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("ElevenLabs API key", text: $settings.elevenLabsKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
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
                    Button("Forget everything", role: .destructive) {
                        controller.forgetAllMemory()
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
