import AppKit
import LyricCore

let arguments = CommandLine.arguments
if arguments.contains("--probe") {
    Task {
        do {
            let snapshot = try MusicBridge.read()
            guard let track = snapshot.track else { print("Music: \(snapshot.state), no current track"); exit(2) }
            let lyrics = try await LyricsService().load(for:track)
            let report: [String:Any] = ["track":track.title,"artist":track.artist,"state":snapshot.state,"position":snapshot.position ?? 0,"duration":track.duration,"source":lyrics.source,"lineCount":lyrics.document.lines.count,"lineIndex":lyrics.document.lineIndex(at:snapshot.position ?? 0) ?? -1]
            print(String(data:try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!)
            exit(0)
        } catch { fputs("\(error.localizedDescription)\n",stderr); exit(1) }
    }
    dispatchMain()
} else if let index = arguments.firstIndex(of:"--render-preview"), arguments.count > index + 1 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let view = OverlayView(frame:NSRect(x:0,y:0,width:760,height:164))
    view.title = "浮光歌词 · APPLE MUSIC"; view.current = "让歌词，跟随你的音乐"
    view.songTitle = "让歌词，跟随你的音乐"; view.artist = "浮光歌词 · 界面预览"
    view.next = "保持专注，也不错过这一句"; view.clock = "界面预览  1:24"
    view.previous = "让每一个音符，在此刻停留"; view.playing = true
    view.duration = 200; view.position = 84; view.favorited = true; view.favoriteEnabled = true; view.searchEnabled = true
    view.previous2 = "在安静的时光里"; view.next2 = "把喜欢的旋律留在眼前"
    if arguments.contains("--floating-toolbar") { view.floatingHovered = true; view.controlsEnabled = true }
    if arguments.contains("--compact") { view.frame.size = NSSize(width:236,height:68); view.topInset = 38; view.notchWidth = 180; view.mode = .compact }
    if arguments.contains("--fullscreen") { view.frame.size = NSSize(width:236,height:38); view.topInset = 38; view.notchWidth = 180; view.mode = .compact; view.compactLyricsHidden = true }
    if arguments.contains("--expanded") { view.frame.size = NSSize(width:620,height:222); view.topInset = 38; view.notchWidth = 180; view.mode = .expanded; view.controlsEnabled = true; view.seekEnabled = true }
    if view.mode == .floating {
        if let at = arguments.firstIndex(of: "--floating-font"), arguments.count > at + 1,
           let size = Double(arguments[at + 1]) {
            view.fontSize = max(12, min(38, size))
        }
        if arguments.contains("--floating-minimum") { view.fontSize = 12 }
        view.frame.size = WindowGeometry.floatingPanelSize(fontSize: view.fontSize)
        if arguments.contains("--floating-narrow") { view.frame.size.width = min(view.frame.width, 360) }
        if let at = arguments.firstIndex(of: "--floating-opacity"), arguments.count > at + 1,
           let opacity = Double(arguments[at + 1]) {
            view.lyricOpacity = max(FloatingLyricAppearance.minimumOpacity, min(1, opacity))
        }
        if let at = arguments.firstIndex(of: "--floating-color"), arguments.count > at + 1,
           let tint = LyricTint(rawValue: arguments[at + 1]) {
            view.lyricColor = tint.color
        }
        view.lineProgress = 0.48
    }
    if let at = arguments.firstIndex(of:"--marquee-time"), arguments.count > at+1 {
        view.current = "让每一个音符在此刻停留，让完整的歌词跟随音乐缓缓流动"
        view.previewMarqueeElapsed = Double(arguments[at+1]) ?? 0
    }
    if let artIndex = arguments.firstIndex(of:"--artwork"), arguments.count > artIndex+1 { view.artwork = NSImage(contentsOfFile:arguments[artIndex+1]) }
    try view.renderPNG(to:URL(fileURLWithPath:arguments[index+1]))
} else {
    let app = NSApplication.shared
    let delegate = AppController()
    app.delegate = delegate
    app.run()
}
