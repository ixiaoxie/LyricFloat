import AppKit
import ApplicationServices
import LyricCore

/// Navigates the native Music UI without changing its transport or library.
final class MusicLyricsNavigator {
    enum Destination { case music, lyrics }
    private let queue = DispatchQueue(label:"LyricFloat.MusicLyricsNavigation",qos:.userInitiated)
    private(set) var busy = false
    static var trusted:Bool { AXIsProcessTrusted() }
    static func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func open(completion:@escaping (Result<Destination,Error>) -> Void) {
        guard !busy else { return }
        busy = true
        let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = true
        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:"/System/Applications/Music.app"),configuration:configuration) { [weak self] app,error in
            guard let self else { return }
            guard let app else {
                DispatchQueue.main.async { self.busy = false; completion(.failure(error ?? NavigationError("无法打开 Apple Music。"))) }; return
            }
            // Opening Music needs no Accessibility permission. Only UI navigation does.
            guard Self.trusted else {
                DispatchQueue.main.async { self.busy = false; completion(.success(.music)) }
                return
            }
            self.queue.async {
                let result = Result { try self.navigate(pid:app.processIdentifier); return Destination.lyrics }
                DispatchQueue.main.async { self.busy = false; completion(result) }
            }
        }
    }
    private func navigate(pid:pid_t) throws {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application,0.2)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var lastAction:MusicLyricsStep?
        var actionAt = 0.0
        while ProcessInfo.processInfo.systemUptime < deadline {
            let windows = elements(application,kAXWindowsAttribute)
            let playerWindow = windows.first { candidate in
                find(candidate,deadline:deadline) { self.string($0,kAXIdentifierAttribute) == "Music.nowPlaying.dismissalGrabber" } != nil
            }
            let window = playerWindow ?? element(application,kAXFocusedWindowAttribute) ?? windows.first { string($0,kAXSubroleAttribute) == kAXStandardWindowSubrole } ?? windows.first
            guard let window else { Thread.sleep(forTimeInterval:0.1); continue }
            let player = find(window,deadline:deadline) { self.string($0,kAXIdentifierAttribute) == "Music.nowPlaying.dismissalGrabber" }
            let lyrics = find(window,deadline:deadline) { self.string($0,kAXIdentifierAttribute) == "Music.nowPlaying.footerButton.lyrics" }
            let fullScreen = bool(window,"AXFullScreen") ?? false
            let step = MusicLyricsStep.next(fullScreen:fullScreen,playerVisible:player != nil,lyricsOn:lyrics.flatMap { self.bool($0,kAXValueAttribute) },minimized:bool(window,kAXMinimizedAttribute) ?? false)
            if step == .done { AXUIElementPerformAction(window,kAXRaiseAction as CFString); return }
            // Wait for each state transition to settle before another command; never double-toggle.
            if step == lastAction {
                if ProcessInfo.processInfo.systemUptime-actionAt > 2 { throw NavigationError("Music 界面未响应，请在 Music 中打开「窗口 → 播放中」后重试。") }
                Thread.sleep(forTimeInterval:0.1); continue
            }
            switch step {
            case .restoreWindow:
                guard AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanFalse) == .success else { throw NavigationError("无法恢复 Music 窗口，请先手动打开 Music 后重试。") }
            case .leaveFullScreen:
                guard AXUIElementSetAttributeValue(window,"AXFullScreen" as CFString,kCFBooleanFalse) == .success else { throw NavigationError("无法退出 Music 全屏，请先退出全屏后重试。") }
            case .openPlayer:
                guard let menu = element(application,kAXMenuBarAttribute),
                      let item = find(menu,deadline:deadline,matching: { node in
                          self.string(node,kAXIdentifierAttribute) == "kImmersionPlayerWindowCommand" ||
                          (self.string(node,kAXRoleAttribute) == kAXMenuItemRole && ["播放中","Now Playing"].contains(self.string(node,kAXTitleAttribute)))
                      }) else { throw NavigationError("此版本 Music 未提供可识别的「播放中」入口。Music 已打开，可手动进入歌词界面。") }
                try press(item)
            case .showLyrics:
                guard let lyrics else { continue }
                if bool(lyrics,kAXEnabledAttribute) == false { throw NavigationError("Music 当前歌曲没有可显示的歌词。") }
                try press(lyrics)
            case .unavailable:
                Thread.sleep(forTimeInterval:0.1); continue
            case .done: return
            }
            lastAction = step; actionAt = ProcessInfo.processInfo.systemUptime
            Thread.sleep(forTimeInterval:0.1)
        }
        throw NavigationError("打开 Music 歌词界面超时，请确认 Music 没有被对话框阻挡后重试。")
    }
    private func press(_ element:AXUIElement) throws {
        guard AXUIElementPerformAction(element,kAXPressAction as CFString) == .success else { throw NavigationError("Music 控件暂时无法操作，请稍后重试。") }
    }
    private func value(_ element:AXUIElement,_ attribute:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,attribute as CFString,&result) == .success else { return nil }
        return result
    }
    private func string(_ element:AXUIElement,_ attribute:String) -> String { value(element,attribute) as? String ?? "" }
    private func bool(_ element:AXUIElement,_ attribute:String) -> Bool? { (value(element,attribute) as? NSNumber)?.boolValue }
    private func elements(_ element:AXUIElement,_ attribute:String) -> [AXUIElement] { value(element,attribute) as? [AXUIElement] ?? [] }
    private func element(_ element:AXUIElement,_ attribute:String) -> AXUIElement? {
        guard let result = value(element,attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
    private func find(_ root:AXUIElement,deadline:Double,matching:(AXUIElement) -> Bool) -> AXUIElement? {
        var stack = [root], visited = 0
        while let node = stack.popLast(), visited < 1800, ProcessInfo.processInfo.systemUptime < deadline {
            visited += 1
            if matching(node) { return node }
            stack.append(contentsOf:elements(node,kAXChildrenAttribute).reversed())
        }
        return nil
    }
}
private struct NavigationError:LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}
