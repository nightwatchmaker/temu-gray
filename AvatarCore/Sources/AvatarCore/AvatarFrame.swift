import Foundation

/// The four art states. The raw value is the file name (without extension), so
/// "which frame" and "which PNG" can never drift apart.
public enum AvatarFrame: String, CaseIterable {
    case idle = "eyes_open_mouth_closed"
    case blink = "eyes_closed_mouth_closed"
    case talk = "eyes_open_mouth_open"
    case talkBlink = "eyes_closed_mouth_open"

    public var fileName: String { rawValue + ".png" }
    public var eyesOpen: Bool { self == .idle || self == .talk }
    public var mouthOpen: Bool { self == .talk || self == .talkBlink }
}

public enum FrameSelector {

    public static func frame(eyesOpen: Bool, mouthOpen: Bool) -> AvatarFrame {
        switch (eyesOpen, mouthOpen) {
        case (true, false): return .idle
        case (false, false): return .blink
        case (true, true): return .talk
        case (false, true): return .talkBlink
        }
    }

    /// Falls back to the nearest frame that actually exists on disk, so a
    /// half-finished art set still animates instead of showing nothing.
    public static func degrade(_ frame: AvatarFrame, available: Set<String>) -> AvatarFrame {
        if available.contains(frame.rawValue) { return frame }
        switch frame {
        case .idle:
            return .idle
        case .blink:
            return available.contains(AvatarFrame.idle.rawValue) ? .idle : .idle
        case .talk, .talkBlink:
            if available.contains(AvatarFrame.talk.rawValue) { return .talk }
            if available.contains(AvatarFrame.idle.rawValue) { return .idle }
            return .idle
        }
    }
}

/// Geometry for the debug avatar, in fractions of the screen width/height so the
/// same numbers work on any device and in tests.
public struct SphereGeometry {
    public static let idleWidthRatio: CGFloat = 0.55
    public static let talkWidthRatio: CGFloat = 0.62
    public static let blinkSquash: CGFloat = 0.55

    public static func size(for frame: AvatarFrame) -> CGSize {
        let width = frame.mouthOpen ? talkWidthRatio : idleWidthRatio
        let squash: CGFloat = (frame == .blink || frame == .talkBlink) ? blinkSquash : 1.0
        return CGSize(width: width, height: width * squash)
    }
}
