import Foundation
import CoreGraphics

public enum OverlayMode: String { case floating, compact, expanded }

public struct ResizeEdges: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let left = Self(rawValue: 1)
    public static let right = Self(rawValue: 2)
    public static let bottom = Self(rawValue: 4)
    public static let top = Self(rawValue: 8)
}

public enum WindowGeometry {
    public static func hideCompactLyrics(hasTrack:Bool, fullScreen:Bool, hideInFullScreen:Bool) -> Bool {
        !hasTrack || (fullScreen && hideInFullScreen)
    }
    public static func dropScreenIndex(at point:CGPoint, screens:[CGRect]) -> Int? {
        if let index = screens.firstIndex(where:{ $0.contains(point) }) { return index }
        // Display gaps and a release exactly on an outer edge choose the nearest display.
        return screens.indices.min { a,b in
            func distance(_ rect:CGRect) -> CGFloat {
                let dx = max(rect.minX-point.x,0,point.x-rect.maxX)
                let dy = max(rect.minY-point.y,0,point.y-rect.maxY)
                return dx*dx + dy*dy
            }
            return distance(screens[a]) < distance(screens[b])
        }
    }
    public static let minimumSize = CGSize(width: 240, height: 64)

    public static func floatingPanelSize(fontSize: CGFloat) -> CGSize {
        CGSize(width: max(160, ceil(fontSize * 18) + 24), height: ceil(fontSize * 2.6) + 42)
    }

    public static func resized(_ frame: CGRect, edges: ResizeEdges, dx: CGFloat, dy: CGFloat) -> CGRect {
        var left = frame.minX, right = frame.maxX, bottom = frame.minY, top = frame.maxY
        if edges.contains(.left) { left = min(left + dx, right - minimumSize.width) }
        if edges.contains(.right) { right = max(right + dx, left + minimumSize.width) }
        if edges.contains(.bottom) { bottom = min(bottom + dy, top - minimumSize.height) }
        if edges.contains(.top) { top = max(top + dy, bottom + minimumSize.height) }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    public static func shouldDock(_ frame: CGRect, screen: CGRect, topInset: CGFloat, notchWidth: CGFloat) -> Bool {
        // Only the central notch region attracts the window; screen corners do not.
        abs(frame.midX - screen.midX) <= max(100, notchWidth / 2 + 40)
            && abs(frame.maxY - (screen.maxY - topInset)) <= 56
    }

    public static func dockedFrame(screen: CGRect, topInset: CGFloat, notchWidth: CGFloat, expanded: Bool, hideLyrics: Bool = false) -> CGRect {
        let width = min(screen.width, expanded ? max(560, screen.width * 0.42) : max(screen.width * 0.16, notchWidth + 56))
        let height = expanded ? topInset + 184 : max(28,topInset) + (hideLyrics ? 0 : 30)
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
    }
    public static func coversFullScreen(_ window:CGRect, screen:CGRect, topInset:CGFloat) -> Bool {
        abs(window.minX-screen.minX) <= 2 && abs(window.maxX-screen.maxX) <= 2
            && abs(window.minY-screen.minY) <= 2 && abs(window.maxY-screen.maxY) <= 2
    }

    public static func hasFullScreenWindow(_ windows:[(owner:Int32,frame:CGRect)],screen:CGRect,topInset:CGFloat) -> Bool {
        let center = CGPoint(x:screen.midX,y:screen.midY)
        guard let foremost = windows.first(where:{ $0.frame.contains(center) }) else { return false }
        // Do not infer the current Space's state from another window of the same app.
        return coversFullScreen(foremost.frame,screen:screen,topInset:topInset)
    }

    public static func visibleFrame(_ frame: CGRect, in screen: CGRect, minimum: CGSize = minimumSize) -> CGRect {
        let width = min(max(minimum.width, frame.width), screen.width)
        let height = min(max(minimum.height, frame.height), screen.height)
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - height), width: width, height: height)
    }
}
