import AppKit

enum LyricTint: String, CaseIterable {
    case white, blue, mint, green, yellow, peach, pink, lavender, red, automatic
    var title: String { switch self {
    case .automatic: return "智能匹配专辑主色"
    case .white: return "纯白"; case .mint: return "薄荷绿"; case .blue: return "系统蓝"
    case .lavender: return "系统紫"; case .peach: return "系统橙"; case .pink: return "系统粉"
    case .green: return "系统绿"; case .yellow: return "系统黄"; case .red: return "系统红"
    } }
    var color: NSColor { switch self {
    case .automatic: return .controlAccentColor
    case .white: return .white
    case .mint: return .systemMint
    case .blue: return .systemBlue
    case .lavender: return .systemPurple
    case .peach: return .systemOrange
    case .pink: return .systemPink
    case .green: return .systemGreen
    case .yellow: return .systemYellow
    case .red: return .systemRed
    } }

    static func configure(_ popup: NSPopUpButton) {
        for tint in allCases {
            popup.addItem(withTitle: tint.title)
            popup.lastItem?.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                tint.color.setFill()
                let swatch = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                swatch.fill()
                NSColor.gray.withAlphaComponent(0.5).setStroke()
                swatch.stroke()
                return true
            }
        }
        popup.setAccessibilityLabel("歌词颜色")
    }
}

enum FloatingLyricAppearance {
    static let opacityKey = "floatingLyricOpacity"
    static let minimumOpacity = 0.2
    static let fontRange = 12...38

    static func opacity(in defaults: UserDefaults) -> Double {
        max(minimumOpacity, min(1, defaults.object(forKey: opacityKey) as? Double ?? 1))
    }

    static func fontSize(in defaults: UserDefaults) -> Int {
        min(fontRange.upperBound, max(fontRange.lowerBound, defaults.object(forKey: "fontSize") as? Int ?? 32))
    }
}

final class AppearanceSettingsController: NSWindowController {
    private let defaults: UserDefaults
    private let follow:MusicFollowController
    private let followToggle = NSButton(checkboxWithTitle:"随 Apple Music 启动/关闭",target:nil,action:nil)
    private let fullScreenToggle = NSButton(checkboxWithTitle:"全屏时隐藏刘海歌词行",target:nil,action:nil)
    private let followStatus = NSTextField(wrappingLabelWithString:"")
    private var activationObserver:NSObjectProtocol?
    var onChange: (() -> Void)?
    var onResetPosition: (() -> Void)?
    private let colors = NSPopUpButton()
    private let opacity = NSSlider()
    private let font = NSStepper()
    private let opacityLabel = NSTextField(labelWithString: "")
    private let fontLabel = NSTextField(labelWithString: "")

    init(defaults: UserDefaults,follow:MusicFollowController) {
        self.defaults = defaults
        self.follow = follow
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:510,height:460),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "浮光歌词设置"; window.isReleasedWhenClosed = false
        super.init(window:window)
        guard let content = window.contentView else { return }
        func label(_ title:String,_ frame:NSRect,_ size:CGFloat = 13) {
            let value = NSTextField(labelWithString:title); value.font = .systemFont(ofSize:size)
            value.frame = frame; content.addSubview(value)
        }
        label("外观",NSRect(x:24,y:235,width:440,height:28),17)
        label("歌词颜色",NSRect(x:24,y:193,width:160,height:22))
        colors.frame = NSRect(x:198,y:188,width:272,height:30)
        LyricTint.configure(colors)
        colors.target = self; colors.action = #selector(change)
        content.addSubview(colors)
        label("悬浮歌词不透明度", NSRect(x: 24, y: 140, width: 170, height: 24))
        opacity.frame = NSRect(x: 200, y: 140, width: 210, height: 24)
        opacity.minValue = FloatingLyricAppearance.minimumOpacity; opacity.maxValue = 1
        opacity.isContinuous = true; opacity.target = self; opacity.action = #selector(change)
        opacity.setAccessibilityLabel("悬浮歌词不透明度")
        content.addSubview(opacity)
        opacityLabel.frame = NSRect(x: 425, y: 140, width: 60, height: 24)
        opacityLabel.alignment = .right; content.addSubview(opacityLabel)
        label("悬浮歌词字号", NSRect(x: 24, y: 92, width: 170, height: 24))
        fontLabel.frame = NSRect(x: 200, y: 92, width: 54, height: 22)
        content.addSubview(fontLabel)
        font.frame = NSRect(x: 255, y: 92, width: 19, height: 24)
        font.minValue = Double(FloatingLyricAppearance.fontRange.lowerBound)
        font.maxValue = Double(FloatingLyricAppearance.fontRange.upperBound)
        font.increment = 1; font.valueWraps = false
        font.target = self; font.action = #selector(change)
        font.setAccessibilityLabel("悬浮歌词字号")
        content.addSubview(font)
        let reset = NSButton(title:"恢复默认外观",target:self,action:#selector(reset))
        reset.bezelStyle = .rounded; reset.frame = NSRect(x:20,y:12,width:136,height:28); content.addSubview(reset)
        let resetPosition = NSButton(title:"重置悬浮窗位置",target:self,action:#selector(resetFloatingPosition))
        resetPosition.frame = NSRect(x:161,y:12,width:150,height:28); content.addSubview(resetPosition)
        for subview in content.subviews { subview.frame.origin.y += 134 }
        label("通用",NSRect(x:24,y:111,width:400,height:22),14)
        followToggle.frame = NSRect(x:24,y:80,width:460,height:26); followToggle.target = self; followToggle.action = #selector(changeFollow)
        content.addSubview(followToggle)
        followStatus.frame = NSRect(x:24,y:36,width:460,height:38); followStatus.font = .systemFont(ofSize:11); followStatus.textColor = .secondaryLabelColor
        content.addSubview(followStatus)
        let system = NSButton(title:"系统登录项设置…",target:self,action:#selector(openLoginSettings)); system.frame = NSRect(x:20,y:4,width:155,height:28); content.addSubview(system)
        for subview in content.subviews { subview.frame.origin.y += 40 }
        fullScreenToggle.frame = NSRect(x:24,y:8,width:460,height:26)
        fullScreenToggle.target = self; fullScreenToggle.action = #selector(changeFullScreen)
        content.addSubview(fullScreenToggle)
        activationObserver = NotificationCenter.default.addObserver(forName:NSApplication.didBecomeActiveNotification,object:nil,queue:.main) { [weak self] _ in self?.refreshFollow() }
        refresh(); window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() { refresh(); showWindow(nil); NSApp.activate(ignoringOtherApps:true); window?.makeKeyAndOrderFront(nil) }
    private func refresh() {
        refreshFollow()
        fullScreenToggle.state = (defaults.object(forKey:"hideLyricsInFullScreen") as? Bool ?? true) ? .on : .off
        refreshAppearance()
    }
    func refreshFollow() {
        followToggle.state = follow.requested ? .on : .off
        followToggle.isEnabled = !follow.busy
        followStatus.stringValue = follow.busy ? "正在更新后台组件…" : follow.statusText
    }
    @objc private func changeFullScreen() {
        defaults.set(fullScreenToggle.state == .on,forKey:"hideLyricsInFullScreen")
        onChange?()
    }
    @objc private func changeFollow() { follow.setEnabled(followToggle.state == .on); refreshFollow() }
    @objc private func openLoginSettings() { follow.openSystemSettings() }
    deinit { if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) } }
    private func updateLabels() {
        opacityLabel.stringValue = "\(Int((opacity.doubleValue*100).rounded()))%"
        fontLabel.stringValue = "\(Int(font.doubleValue.rounded())) pt"
    }
    func refreshAppearance() {
        let tint = LyricTint(rawValue: defaults.string(forKey: "lyricColor") ?? "white") ?? .white
        colors.selectItem(at: LyricTint.allCases.firstIndex(of: tint) ?? 0)
        opacity.doubleValue = FloatingLyricAppearance.opacity(in: defaults)
        font.integerValue = FloatingLyricAppearance.fontSize(in: defaults)
        updateLabels()
    }
    @objc private func change() {
        defaults.set(LyricTint.allCases[max(0,colors.indexOfSelectedItem)].rawValue,forKey:"lyricColor")
        defaults.set(opacity.doubleValue, forKey: FloatingLyricAppearance.opacityKey)
        defaults.set(font.integerValue, forKey: "fontSize")
        updateLabels(); onChange?()
    }
    @objc private func resetFloatingPosition() { onResetPosition?() }
    @objc private func reset() {
        for key in ["lyricColor", "fontSize", FloatingLyricAppearance.opacityKey] { defaults.removeObject(forKey:key) }
        refresh(); onChange?()
    }
}
