import AppKit

public enum ScreenChoice {
    public static func index(under point: CGPoint, in frames: [CGRect]) -> Int? {
        // The pointer's top row is a screen's maxY, which NSMouseInRect counts as inside and CGRect.contains doesn't.
        if let inside = frames.firstIndex(where: { NSMouseInRect(point, $0, false) }) { return inside }
        return frames.indices.min { distance(point, frames[$0]) < distance(point, frames[$1]) }
    }

    private static func distance(_ point: CGPoint, _ frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return dx * dx + dy * dy
    }
}
