import AppKit
import LyricCore
import LyricFollowSupport

final class Watcher:NSObject,NSApplicationDelegate {
    private var observers:[NSObjectProtocol] = []
    private var preferencesObserver:NSObjectProtocol?
    private var launching = false
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier:FollowStore.helperID).count <= 1 else { NSApp.terminate(nil); return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,NSWorkspace.didWakeNotification] {
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in self?.reconcile() })
        }
        preferencesObserver = DistributedNotificationCenter.default().addObserver(forName:FollowStore.changed,object:nil,queue:.main) { [weak self] _ in self?.reconcile() }
        reconcile()
    }
    private func reconcile() {
        guard FollowStore.enabled else { NSApp.terminate(nil); return }
        guard !launching, let session = FollowStore.session else { return }
        let action = MusicFollowPolicy.action(enabled:true,session:session,handled:FollowStore.handled,mainRunning:FollowStore.mainRunning,mainExiting:FollowStore.value("exitingSession") != nil)
        guard action != .none else { return }
        FollowStore.set("handledSession",session)
        guard action == .launch else { return }
        // Resolve the containing app, never a cached absolute path or another installed copy.
        let main = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard Bundle(url:main)?.bundleIdentifier == FollowStore.mainID else {
            FollowStore.set("lastError","无法定位浮光歌词主程序，请重新安装。"); return
        }
        launching = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["--music-follow-session",session]
        NSWorkspace.shared.openApplication(at:main,configuration:configuration) { [weak self] _,error in
            DispatchQueue.main.async {
                self?.launching = false
                FollowStore.set("lastError",error.map { "自动启动失败：\($0.localizedDescription)" })
                // A new Music process may have appeared while opening the app.
                if FollowStore.session != session { self?.reconcile() }
            }
        }
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let watcher = Watcher()
app.delegate = watcher
app.run()
