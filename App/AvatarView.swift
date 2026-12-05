import SwiftUI
import AvatarCore

struct AvatarView: View {
    let frame: AvatarFrame
    let source: AvatarSource
    let art: ArtLoader

    var body: some View {
        GeometryReader { proxy in
            if source == .pngFrames, let image = art.image(for: frame) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                let size = SphereGeometry.size(for: frame)
                Circle()
                    .fill(color)
                    .frame(width: proxy.size.width * size.width,
                           height: proxy.size.width * size.height)
                    .animation(.easeOut(duration: 0.08), value: frame)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    private var color: Color {
        switch frame {
        case .idle, .blink: return .blue
        case .talk, .talkBlink: return .green
        }
    }
}
