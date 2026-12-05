import SwiftUI
import UIKit
import AvatarCore

struct ContentView: View {
    @StateObject private var settings: Settings
    @StateObject private var controller: AvatarController
    @State private var showSettings = false
    @State private var showDebug = false

    @MainActor
    init() {
        let settings = Settings()
        _settings = StateObject(wrappedValue: settings)
        _controller = StateObject(wrappedValue: AvatarController(settings: settings))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            AvatarView(frame: controller.frame,
                       source: settings.avatarSource,
                       art: controller.art)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                        .opacity(statusColor == .clear ? 0 : 0.7)
                    Spacer()
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.22))
                            .padding(12)
                    }
                }
                Spacer()
                caption
            }
            .padding(24)
        }
        .statusBarHidden(true)
        .contentShape(Rectangle())
        .onTapGesture(count: 3) {
            showDebug = true
        }
        .onTapGesture {
            switch controller.state {
            case .speaking:
                controller.interrupt()
            default:
                if !settings.isConfigured { showSettings = true }
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            controller.start()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings, controller: controller)
        }
        .sheet(isPresented: $showDebug) {
            DebugOverlay(controller: controller, settings: settings)
        }
    }

    private var statusColor: Color {
        switch controller.state {
        case .idle: return .clear
        case .listening: return .cyan
        case .thinking: return .orange
        case .speaking: return .green
        case .error: return .red
        }
    }

    @ViewBuilder
    private var caption: some View {
        switch controller.state {
        case .error(let message):
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.bottom, 12)
        default:
            if !controller.caption.isEmpty {
                Text(controller.caption)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.bottom, 12)
            }
        }
    }
}
