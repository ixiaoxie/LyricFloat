import AppKit
import ServiceManagement
import LyricCore
import LyricFollowSupport
import OSLog

final class MusicFollowController {
    private let log = Logger(subsystem: FollowStore.mainID, category: "MusicFollow")
    private let service = SMAppService.loginItem(identifier:FollowStore.helperID)
    private var terminationObserver:NSObjectProtocol?
    private var launchObserver:NSObjectProtocol?
    private var ownedSession:String?
    private var exiting = false
    var onChange:(() -> Void)?
    var onMusicExit:(() -> Void)?
    private(set) var busy = false
    private var error:String?
    var requested:Bool { FollowStore.enabled }
    var active:Bool { requested && service.status == .enabled && FollowStore.helperRunning }
    var statusText:String {
        if let error { return error }
        if !requested { return "已关闭；浮光歌词独立运行。" }
        switch service.status {
        case .enabled:
            guard FollowStore.helperRunning else { return "已注册，但后台组件未运行；请关闭后重新开启此选项。" }
            return (FollowStore.value("lastError") as? String) ?? "已启用；后台监听 Music 启动，主程序随 Music 退出。"
        case .requiresApproval: return "等待系统允许，请在「登录项与扩展」中启用后台组件。"
        case .notRegistered: return "后台组件未注册，请重新开启此选项。"
        case .notFound: return "找不到后台组件，请从完整安装包重新安装。"
        @unknown default: return "无法确认后台组件状态。"
        }
    }
    func start() {
        if requested && (FollowStore.value("registeredHelperID") as? String) != FollowStore.helperID {
            setEnabled(true)
        }
        // A manual launch always remains usable, even with Music absent.
        ownedSession = FollowStore.session
        FollowStore.set("exitingSession",nil)
        if let session = ownedSession { FollowStore.set("handledSession",session) }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main) { [weak self] event in
            guard let self, !self.exiting,
                  (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.Music" else { return }
            self.ownedSession = FollowStore.session
            if let session = self.ownedSession { FollowStore.set("handledSession",session) }
        }
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { [weak self] event in
            guard let self else { return }
            let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if MusicFollowPolicy.shouldExit(enabled:self.active,terminatedBundle:app?.bundleIdentifier,musicStillRunning:FollowStore.music != nil) { self.onMusicExit?() }
        }
    }
    func setEnabled(_ enabled:Bool) {
        guard !busy else { return }
        busy = true; error = nil; onChange?()
        if let session = FollowStore.session { FollowStore.set("handledSession",session) }
        FollowStore.set("enabled",enabled)
        if enabled { FollowStore.set("lastError",nil) }
        FollowStore.notify()
        Task { @MainActor in
            await self.retirePreviousHelper()
            var operation = enabled ? "注册后台组件" : "注销后台组件"
            do {
                if enabled {
                    if self.service.status != .enabled && self.service.status != .requiresApproval { try self.service.register() }
                    FollowStore.set("registeredHelperID",FollowStore.helperID)
                    for _ in 0..<25 {
                        if self.service.status != .enabled || FollowStore.helperRunning { break }
                        try? await Task.sleep(nanoseconds:200_000_000)
                    }
                    if self.service.status == .enabled && !FollowStore.helperRunning {
                        FollowStore.set("enabled",false); FollowStore.notify()
                        operation = "清理未能启动的后台组件"
                        try await self.service.unregister()
                        FollowStore.set("registeredHelperID",nil)
                        self.error = "后台组件未能启动，已停止跟随；请重新开启或重新安装。"
                    }
                } else {
                    if self.service.status == .enabled || self.service.status == .requiresApproval {
                        try await self.service.unregister()
                    }
                    FollowStore.set("registeredHelperID",nil)
                }
            } catch {
                FollowStore.set("enabled",false); FollowStore.notify()
                let failure = error as NSError
                self.log.error("\(operation, privacy: .public)失败（\(failure.domain, privacy: .public) \(failure.code)）：\(failure.localizedDescription, privacy: .public)")
                self.error = "\(operation)失败：\(failure.localizedDescription)"
            }
            self.busy = false; self.onChange?()
        }
    }
    private func retirePreviousHelper() async {
        guard let previous = FollowStore.value("registeredHelperID") as? String, previous != FollowStore.helperID else { return }
        let old = SMAppService.loginItem(identifier: previous)
        guard old.status == .enabled || old.status == .requiresApproval else { return }
        do {
            try await old.unregister()
        } catch {
            // Service Management may only resolve a legacy login item from its original bundle.
            let failure = error as NSError
            log.notice("跳过旧后台组件 \(previous, privacy: .public) 的注销（\(failure.domain, privacy: .public) \(failure.code)）")
        }
    }
    func markExit() {
        guard !exiting else { return }
        exiting = true
        // Do not claim a new Music process that races with this app's termination.
        FollowStore.set("exitingSession",ownedSession ?? "noMusic")
        if let session = ownedSession { FollowStore.set("handledSession",session) }
    }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
    deinit {
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
    }
}
