import AppKit
import ApplicationServices

/// Fallback for streaming tracks whose scripting favorite setter is ignored by Music.
/// Only targets the current player's context menu, never a selected library row.
enum MusicFavoriteControl {
    static func set(_ desired:Bool, track:MusicTrack) throws -> Bool {
        guard AXIsProcessTrusted() else {
            throw MusicError.unavailable("这首流媒体歌曲需要通过 Music 原生菜单设置喜欢。请在系统设置 → 隐私与安全性 → 辅助功能中允许浮光歌词后重试。")
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.Music").first else {
            throw MusicError.unavailable("Apple Music 已退出。")
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.2)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        let windows = attribute(root,kAXWindowsAttribute) as? [AXUIElement] ?? []
        var target:(AXUIElement,AXUIElement)?
        for window in windows {
            if let button = find(window,deadline:deadline,matching:{ text($0,kAXIdentifierAttribute) == "Music.miniPlayer.contextMenu" }) {
                target = (window,button); break
            }
        }
        guard let (_,button) = target else {
            throw MusicError.unavailable("请打开 Music 普通播放窗口后再点喜欢；当前界面没有可识别的歌曲菜单。")
        }
        func checkedSnapshot() throws -> MusicSnapshot {
            let state = try MusicBridge.read(timeout:2)
            guard state.track?.key == track.key else {
                throw MusicError.unavailable("歌曲已切换，已停止修改喜欢状态。")
            }
            return state
        }
        if try checkedSnapshot().favorited == desired { return desired }
        guard AXUIElementPerformAction(button,kAXPressAction as CFString) == .success else {
            throw MusicError.unavailable("无法打开 Music 当前歌曲菜单，请在 Music 中重试。")
        }
        defer {
            // Dismiss only the context menu we opened, including on track-change/error paths.
            if let menu = find(button,deadline:ProcessInfo.processInfo.systemUptime+0.3,matching:{ text($0,kAXRoleAttribute) == kAXMenuRole }) {
                AXUIElementPerformAction(menu,kAXCancelAction as CFString)
            }
        }
        var item:AXUIElement?
        while ProcessInfo.processInfo.systemUptime < deadline {
            item = find(button,deadline:deadline,matching:{ text($0,kAXIdentifierAttribute) == "doFavorite:" })
            if item != nil { break }
            Thread.sleep(forTimeInterval:0.05)
        }
        guard let item else { throw MusicError.unavailable("Music 未提供当前歌曲的喜欢菜单，请在 Music 中操作。") }
        // A delayed scripting write may have completed while the menu was opening.
        if try checkedSnapshot().favorited == desired { return desired }
        let title = text(item,kAXTitleAttribute)
        let add = ["喜爱","喜欢","Favorite","Love"].contains(title)
        let remove = ["撤销喜爱","取消喜爱","取消喜欢","Undo Favorite","Unfavorite","Remove from Favorites","Unlove"].contains(title)
        guard add || remove else { throw MusicError.unavailable("无法确认 Music 喜欢菜单的状态，未执行操作。") }
        if (desired && add) || (!desired && remove) {
            guard AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else {
                throw MusicError.unavailable("Music 喜欢菜单暂时无法操作，请稍后重试。")
            }
        }
        for _ in 0..<8 {
            if try checkedSnapshot().favorited == desired { return desired }
            Thread.sleep(forTimeInterval:0.2)
        }
        throw MusicError.unavailable("Music 尚未确认喜欢状态，请查看 Music 中的收藏状态。")
    }
    private static func attribute(_ element:AXUIElement,_ name:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,name as CFString,&result) == .success else { return nil }
        return result
    }
    private static func text(_ element:AXUIElement,_ name:String) -> String { attribute(element,name) as? String ?? "" }
    private static func find(_ root:AXUIElement,deadline:Double,matching:(AXUIElement)->Bool) -> AXUIElement? {
        var stack = [root], count = 0
        while let node = stack.popLast(), count < 2000, ProcessInfo.processInfo.systemUptime < deadline {
            count += 1
            if matching(node) { return node }
            stack.append(contentsOf:(attribute(node,kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed())
        }
        return nil
    }
}
