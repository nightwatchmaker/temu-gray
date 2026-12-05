import SwiftUI
import AvatarCore

/// The only way to see inside a build from the iPad itself, which matters because
/// there is no Mac to attach a debugger to. Triple-tap the avatar to open it.
struct DebugOverlay: View {
    @ObservedObject var controller: AvatarController
    @ObservedObject var settings: Settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("State") {
                    LabeledContent("State", value: stateText)
                    LabeledContent("Frame", value: controller.frame.rawValue)
                    LabeledContent("Wake score", value: String(format: "%.2f", controller.lastWakeScore))
                    LabeledContent("Key store", value: KeyStore.shared.backend.rawValue)
                    LabeledContent("Avatar source", value: settings.avatarSource.rawValue)
                }

                Section("Last transcript") {
                    Text(controller.lastTranscript.isEmpty ? "—" : controller.lastTranscript)
                        .font(.callout)
                }

                Section("Caption") {
                    Text(controller.caption.isEmpty ? "—" : controller.caption)
                        .font(.callout)
                }

                Section("Art") {
                    LabeledContent("Frames found", value: "\(controller.art.available.count)/4")
                    ForEach(controller.art.searched, id: \.self) { path in
                        Text(path).font(.caption2).foregroundStyle(.secondary)
                    }
                }

                if !controller.debugLines.isEmpty {
                    Section("Events") {
                        ForEach(Array(controller.debugLines.suffix(20).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Debug")
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private var stateText: String {
        switch controller.state {
        case .idle: return "idle"
        case .listening: return "listening"
        case .thinking: return "thinking"
        case .speaking: return "speaking"
        case .error(let message): return "error: \(message)"
        }
    }
}
