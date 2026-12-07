import AppKit
import LyricCore

final class WindowCoordinator: NSObject {
    let panel: LyricPanel
    let view: OverlayView
    let islandView = OverlayView(frame:NSRect(x:0,y:0,width:240,height:62))
    let islandPanel: LyricPanel
    private let unlockPanel = LyricPanel(contentRect: NSRect(x: 0, y: 0, width: 25, height: 22),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let defaults: UserDefaults
    private(set) var floatingFrame: NSRect
    private(set) var externalFullScreen = false
    var floatingEnabled: Bool { defaults.bool(forKey:"floatingEnabled") }
    var islandEnabled: Bool { defaults.bool(forKey:"islandEnabled") }
    private var hasTrack = false
    private var hideCompactLyrics: Bool { WindowGeometry.hideCompactLyrics(hasTrack:hasTrack,fullScreen:externalFullScreen,hideInFullScreen:defaults.object(forKey:"hideLyricsInFullScreen") as? Bool ?? true) }
    private var dockScreenID: NSNumber?
    private var interacting = false
    private var animating = false
    private var waitForExit = false
    private var waitForEntry = false
    private var outsideSince: Double?
    private var hoverTimer: Timer?
    private var fullScreenTimer: Timer?
    private var animationTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?

    init(panel: LyricPanel, view: OverlayView, defaults: UserDefaults) {
        self.panel = panel; self.view = view; self.defaults = defaults
        floatingFrame = panel.frame
        islandPanel = LyricPanel(contentRect:islandView.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        super.init()
        configureUnlockPanel()
        islandPanel.title = "浮光歌词 · 刘海"
        islandPanel.level = .statusBar
        islandPanel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        islandPanel.backgroundColor = .clear; islandPanel.isOpaque = false; islandPanel.hasShadow = true
        islandPanel.hidesOnDeactivate = false; islandPanel.isReleasedWhenClosed = false; islandPanel.contentView = islandView
        islandView.mode = .compact; islandView.allowsDragging = true
        if defaults.object(forKey:"floatingEnabled") == nil { defaults.set(!defaults.bool(forKey:"islandDocked"),forKey:"floatingEnabled") }
        if defaults.object(forKey:"islandEnabled") == nil { defaults.set(defaults.bool(forKey:"islandDocked"),forKey:"islandEnabled") }
        if let saved = defaults.string(forKey:"floatingFrame") { floatingFrame = NSRectFromString(saved) }
        else if let origin = defaults.string(forKey:"windowOrigin") { floatingFrame.origin = NSPointFromString(origin) }
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(floatingFrame) }) ?? NSScreen.main
        floatingFrame = fittedFloatingFrame(centerX: floatingFrame.midX, bottomY: floatingFrame.minY, on: screen)
        panel.setFrame(floatingFrame,display:true); view.mode = .floating
        dockScreenID = defaults.object(forKey:"dockScreenID") as? NSNumber
        view.onInteractionEnd = { [weak self] in self?.finishInteraction() }
        islandView.onInteraction = { [weak self] active in self?.interacting = active; self?.outsideSince = nil; if active { self?.cancelAnimation() } }
        islandView.onInteractionEnd = { [weak self] in
            guard let self else { return }
            let screens = NSScreen.screens
            if let index = WindowGeometry.dropScreenIndex(at:NSEvent.mouseLocation,screens:screens.map { $0.frame }) {
                self.dock(on:screens[index])
            }
        }
        islandView.onActivate = { [weak self] in self?.showExpanded() }
        hoverTimer = Timer(timeInterval:0.08,repeats:true) { [weak self] _ in self?.checkHover() }
        fullScreenTimer = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.refreshFullScreen() }
        if let hoverTimer { RunLoop.main.add(hoverTimer,forMode:.common) }
        if let fullScreenTimer { RunLoop.main.add(fullScreenTimer,forMode:.common) }
        screenObserver = NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in self?.screensChanged() }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main) { [weak self] _ in
            // Space notifications may precede the final on-screen window list.
            self?.refreshFullScreen(forceLayout:true)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak self] in self?.refreshFullScreen(forceLayout:true) }
        }
        if let screen = dockScreen { changeMode(.compact,on:screen,animated:false) }
        syncVisibility(); refreshFullScreen()
    }
    deinit {
        hoverTimer?.invalidate(); fullScreenTimer?.invalidate(); animationTimer?.invalidate()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
    }
    private func configureUnlockPanel() {
        unlockPanel.title = "解锁悬浮歌词"
        unlockPanel.level = panel.level
        unlockPanel.collectionBehavior = panel.collectionBehavior
        unlockPanel.isOpaque = false
        unlockPanel.backgroundColor = .clear
        unlockPanel.hidesOnDeactivate = false
        unlockPanel.isReleasedWhenClosed = false
        let button = TransportButton(frame: unlockPanel.contentLayoutRect)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "解锁悬浮歌词")
        button.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        button.contentTintColor = .labelColor
        button.setAccessibilityLabel("解锁悬浮歌词")
        button.toolTip = "解锁悬浮歌词"
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        button.layer?.cornerRadius = 7
        button.target = self
        button.action = #selector(unlockFloatingLyrics)
        unlockPanel.contentView = button
    }

    @objc private func unlockFloatingLyrics() { view.onToggleFloatingLock?() }

    func setFloatingLocked(_ locked: Bool) {
        panel.ignoresMouseEvents = locked
        view.floatingLocked = locked
        if !locked && unlockPanel.isVisible { view.floatingHovered = true }
        refreshFloatingHover()
    }

    private func syncUnlockPanel() {
        guard panel.isVisible, view.floatingLocked else {
            if unlockPanel.isVisible { unlockPanel.orderOut(nil) }
            return
        }
        let frame = panel.convertToScreen(view.convert(view.floatingLockFrame, to: nil))
        if unlockPanel.frame != frame { unlockPanel.setFrame(frame, display: true) }
        if !unlockPanel.isVisible { unlockPanel.orderFrontRegardless() }
    }

    private func screenID(_ screen:NSScreen) -> NSNumber? { screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
    private var dockScreen:NSScreen? {
        if let saved = NSScreen.screens.first(where: { screenID($0) == dockScreenID }) { return saved }
        guard let chosen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        // Pin the actual display; NSScreen.main changes when a settings window becomes key.
        dockScreenID = screenID(chosen); defaults.set(dockScreenID,forKey:"dockScreenID")
        return chosen
    }
    private func notchWidth(_ screen:NSScreen) -> CGFloat {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return 0 }
        return max(0,right.minX-left.maxX)
    }
    func setHasTrack(_ value:Bool) {
        guard hasTrack != value else { return }
        hasTrack = value
        if let screen = dockScreen { changeMode(islandView.mode,on:screen,animated:false) }
    }
    func refreshDisplayPreferences() {
        if let screen = dockScreen { changeMode(islandView.mode,on:screen,animated:false) }
    }
    func syncVisibility() {
        if floatingEnabled { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        if islandEnabled { islandPanel.orderFrontRegardless() } else { islandPanel.orderOut(nil) }
        refreshFloatingHover()
    }
    func setFloatingEnabled(_ enabled:Bool) { defaults.set(enabled,forKey:"floatingEnabled"); syncVisibility() }
    func setIslandEnabled(_ enabled:Bool) {
        defaults.set(enabled,forKey:"islandEnabled")
        if enabled, let screen = dockScreen { changeMode(.compact,on:screen,animated:false) }
        waitForExit = false; waitForEntry = false; syncVisibility(); refreshFullScreen()
    }
    func finishInteraction() {
        let screen = panel.screen ?? NSScreen.main
        if let screen, WindowGeometry.shouldDock(panel.frame,screen:screen.frame,topInset:screen.safeAreaInsets.top,notchWidth:notchWidth(screen)) {
            // Opening the independent island never disables the floating component.
            floatingFrame = fittedFloatingFrame(centerX: floatingFrame.midX, bottomY: floatingFrame.minY, on: screen)
            panel.setFrame(floatingFrame,display:true); dock(on:screen)
        } else {
            floatingFrame = fittedFloatingFrame(centerX: panel.frame.midX, bottomY: panel.frame.minY, on: screen)
            panel.setFrame(floatingFrame, display: true)
        }
        saveFloating()
    }
    func dock(on screen:NSScreen? = nil, animated:Bool = true) {
        guard let screen = screen ?? dockScreen else { return }
        dockScreenID = screenID(screen); defaults.set(dockScreenID,forKey:"dockScreenID")
        defaults.set(true,forKey:"islandEnabled"); waitForExit = true; waitForEntry = false
        changeMode(.compact,on:screen,animated:animated); syncVisibility(); refreshFullScreen()
    }
    func showExpanded() {
        guard let screen = dockScreen else { return }
        if !islandEnabled { setIslandEnabled(true) }
        waitForExit = false; waitForEntry = true
        changeMode(.expanded,on:screen)
    }
    func reset() {
        guard let screen = NSScreen.main else { return }
        floatingFrame = fittedFloatingFrame(centerX: screen.visibleFrame.midX, bottomY: screen.visibleFrame.minY + 68, on: screen)
        panel.setFrame(floatingFrame,display:true); saveFloating(); setFloatingEnabled(true)
    }
    private func saveFloating() { defaults.set(NSStringFromRect(floatingFrame),forKey:"floatingFrame") }
    func refreshFloatingSize() {
        let current = panel.frame
        let next = fittedFloatingFrame(centerX: current.midX, bottomY: current.minY, on: panel.screen ?? NSScreen.main)
        guard next != current else { return }
        floatingFrame = next
        panel.setFrame(next, display: true)
        saveFloating()
        refreshFloatingHover()
    }

    private func fittedFloatingFrame(centerX: CGFloat, bottomY: CGFloat, on screen: NSScreen?) -> NSRect {
        let size = WindowGeometry.floatingPanelSize(fontSize: view.fontSize)
        let frame = NSRect(origin: NSPoint(x: centerX - size.width / 2, y: bottomY), size: size)
        guard let screen else { return frame }
        return WindowGeometry.visibleFrame(frame, in: screen.visibleFrame, minimum: .zero)
    }
    private func changeMode(_ mode:OverlayMode,on screen:NSScreen,animated:Bool = true) {
        cancelAnimation()
        islandView.topInset = screen.safeAreaInsets.top; islandView.notchWidth = notchWidth(screen)
        islandView.compactLyricsHidden = hideCompactLyrics; islandView.mode = mode
        let target = WindowGeometry.dockedFrame(screen:screen.frame,topInset:screen.safeAreaInsets.top,notchWidth:notchWidth(screen),expanded:mode == .expanded,hideLyrics:hideCompactLyrics)
        guard animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { islandPanel.setFrame(target,display:true); return }
        let start = islandPanel.frame, began = ProcessInfo.processInfo.systemUptime
        animating = true
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1,(ProcessInfo.processInfo.systemUptime-began)/0.23)
            let eased = CGFloat((1-cos(t * .pi))/2)
            self.islandPanel.setFrame(NSRect(x:start.minX+(target.minX-start.minX)*eased,y:start.minY+(target.minY-start.minY)*eased,
                width:start.width+(target.width-start.width)*eased,height:start.height+(target.height-start.height)*eased),display:true)
            if t == 1 { self.cancelAnimation() }
        }
        animationTimer = timer; RunLoop.main.add(timer,forMode:.common)
    }
    private func cancelAnimation() { animationTimer?.invalidate(); animationTimer = nil; animating = false }
    private func checkHover() {
        refreshFloatingHover()
        guard islandEnabled, islandPanel.isVisible, !interacting, !animating, let screen = dockScreen else { return }
        let inside = islandPanel.frame.contains(NSEvent.mouseLocation)
        if waitForEntry { if inside { waitForEntry = false }; return }
        if waitForExit { if !inside { waitForExit = false }; return }
        if inside {
            outsideSince = nil
            if islandView.mode == .compact { changeMode(.expanded,on:screen) }
        } else if islandView.mode == .expanded {
            let now = ProcessInfo.processInfo.systemUptime
            if let outsideSince, now-outsideSince > 0.32 { self.outsideSince = nil; changeMode(.compact,on:screen) }
            else if outsideSince == nil { outsideSince = now }
        }
    }
    func refreshFloatingHover() {
        syncUnlockPanel()
        view.floatingHovered = panel.isVisible && !panel.ignoresMouseEvents && view.containsFloatingPointer(NSEvent.mouseLocation)
    }
    private func refreshFullScreen(forceLayout:Bool = false) {
        guard islandEnabled, let screen = dockScreen, !interacting else { return }
        let value = FullScreenMonitor.hasFullScreenWindow(on:screen)
        guard value != externalFullScreen || forceLayout else { return }
        externalFullScreen = value
        if value && hideCompactLyrics { waitForExit = true; waitForEntry = false }
        changeMode(value && hideCompactLyrics ? .compact : islandView.mode,on:screen)
    }
    private func screensChanged() {
        if let screen = panel.screen ?? NSScreen.main {
            floatingFrame = fittedFloatingFrame(centerX: floatingFrame.midX, bottomY: floatingFrame.minY, on: screen)
            panel.setFrame(floatingFrame,display:true); saveFloating()
        }
        if let screen = dockScreen { changeMode(.compact,on:screen,animated:false) }
        refreshFullScreen()
    }
}
