import Foundation

public enum PlaybackSeek {
    public static func permitsCommit(scrubbing: Bool, startedTrack: String?, currentTrack: String?) -> Bool {
        guard let currentTrack else { return false }
        if scrubbing { return startedTrack == currentTrack }
        return startedTrack == nil || startedTrack == currentTrack
    }
    public static func target(_ position: Double, duration: Double) -> Double? {
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        return max(0,min(position,max(0,duration-0.05)))
    }
}
