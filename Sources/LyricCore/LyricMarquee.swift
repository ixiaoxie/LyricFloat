import Foundation

public enum LyricMarquee {
    public static func offset(elapsed:Double,textWidth:Double,viewportWidth:Double) -> Double {
        guard elapsed.isFinite, textWidth.isFinite, viewportWidth.isFinite else { return 0 }
        let distance = max(0,textWidth-viewportWidth)
        guard distance > 0 else { return 0 }
        // Rest at the beginning and end, then repeat from the beginning. Never truncate.
        let phase = max(0,elapsed).truncatingRemainder(dividingBy:distance/24+2)
        return min(distance,max(0,phase-1)*24)
    }
}
