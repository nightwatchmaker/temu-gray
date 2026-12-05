import SwiftUI
import AvatarCore

/// Debug avatar: one sphere whose size and colour encode the frame, so the whole
/// state machine is visible before any art exists.
struct AvatarView: View {
    @State private var frame: AvatarFrame = .idle

    var body: some View {
        GeometryReader { proxy in
            let size = SphereGeometry.size(for: frame)
            let diameter = proxy.size.width * size.width
            let height = proxy.size.width * size.height

            ZStack {
                Circle()
                    .fill(color(for: frame))
                    .frame(width: diameter, height: height)
                    .animation(.easeOut(duration: 0.08), value: frame)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                // Temporary: proves the frame path before audio exists.
                frame = (frame == .idle) ? .talk : .idle
            }
        }
    }

    private func color(for frame: AvatarFrame) -> Color {
        switch frame {
        case .idle, .blink: return .blue
        case .talk, .talkBlink: return .green
        }
    }
}
