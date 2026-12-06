import CoreGraphics

/// Which screen the notch belongs on: the one you're pointing at when you call Case, so it comes to you.
public enum ScreenChoice {
    /// The screen under the pointer, or the nearest one if the pointer sits on an edge between them.
    /// Frames and point are in AppKit's global coordinates (`NSScreen.frame`, `NSEvent.mouseLocation`).
    public static func index(under point: CGPoint, in frames: [CGRect]) -> Int? {
        if let inside = frames.firstIndex(where: { contains($0, point) }) { return inside }
        return frames.indices.min { distance(point, frames[$0]) < distance(point, frames[$1]) }
    }

    /// Counts the top and right edges too: the pointer pinned to the top of a screen sits on its maxY.
    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
    }

    private static func distance(_ point: CGPoint, _ frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return dx * dx + dy * dy
    }
}
