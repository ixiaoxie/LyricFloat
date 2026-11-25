import Foundation

public enum MusicFollowAction: Equatable { case none, record, launch }

public enum MusicFollowPolicy {
    public static func action(enabled:Bool, session:String?, handled:String?, mainRunning:Bool, mainExiting:Bool = false) -> MusicFollowAction {
        guard enabled, let session, session != handled else { return .none }
        if mainRunning && mainExiting { return .none }
        return mainRunning ? .record : .launch
    }
    public static func shouldExit(enabled:Bool, terminatedBundle:String?, musicStillRunning:Bool) -> Bool {
        enabled && terminatedBundle == "com.apple.Music" && !musicStillRunning
    }
}

public enum MusicLyricsStep: Equatable {
    case restoreWindow, leaveFullScreen, openPlayer, showLyrics, done, unavailable
    public static func next(fullScreen:Bool, playerVisible:Bool, lyricsOn:Bool?, minimized:Bool = false) -> Self {
        if minimized { return .restoreWindow }
        if fullScreen { return .leaveFullScreen }
        if !playerVisible { return .openPlayer }
        guard let lyricsOn else { return .unavailable }
        return lyricsOn ? .done : .showLyrics
    }
}
