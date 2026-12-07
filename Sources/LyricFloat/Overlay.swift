import AppKit
import CoreText
import LyricCore

final class LyricPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // The attached island deliberately extends into the camera housing area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class TransportButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        }
        super.draw(dirtyRect)
    }
}

final class SongLinkButton:NSButton {
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds,cursor:.pointingHand) } }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
}

final class OverlayView: NSView {
    var title = "浮光歌词" { didSet { needsDisplay = true } }
    var songTitle = "Apple Music" { didSet { needsDisplay = true } }
    var artist = "" { didSet { needsDisplay = true } }
    var previous2 = "" { didSet { needsDisplay = true } }
    var previous = "" { didSet { needsDisplay = true } }
    var current = "等待 Apple Music" { didSet {
        needsDisplay = true
        if oldValue != current { setAccessibilityLabel(current); marqueeBegan = ProcessInfo.processInfo.systemUptime }
    } }
    var next = "播放一首歌，歌词会在这里同步出现" { didSet { needsDisplay = true } }
    var next2 = "" { didSet { needsDisplay = true } }
    var clock = "" { didSet { needsDisplay = true } }
    var playing = false { didSet { if oldValue != playing { updateControls() }; needsDisplay = true } }
    var controlsEnabled = false { didSet { if oldValue != controlsEnabled { updateControls() } } }
    var seekEnabled = false { didSet { if oldValue != seekEnabled { updateControls() } } }
    var favorited:Bool? { didSet { if oldValue != favorited { updateControls() } } }
    var favoriteFailure: String? { didSet { if oldValue != favoriteFailure { updateControls() } } }
    var favoriteEnabled = false { didSet { if oldValue != favoriteEnabled { updateControls() } } }
    var searchEnabled = false { didSet { searchButton.isEnabled = searchEnabled } }
    var onFavorite:(() -> Void)?
    var onSearch:(() -> Void)?
    var onOpenMusicLyrics:(() -> Void)?
    var artwork: NSImage? { didSet { needsDisplay = true } }
    var fontSize: CGFloat = 32 { didSet { if oldValue != fontSize { needsDisplay = true } } }
    var position: Double = 0 { didSet { if !seek.isScrubbing { seek.doubleValue = position }; needsDisplay = true } }
    var duration: Double = 0 { didSet { seek.maxValue = max(1,duration); seek.isEnabled = seekEnabled && duration > 0 } }
    var lineProgress: Double? { didSet { if oldValue != lineProgress { needsDisplay = true } } }
    var lyricColor: NSColor = .white { didSet { needsDisplay = true } }
    var lyricOpacity: CGFloat = 1 { didSet { if oldValue != lyricOpacity { needsDisplay = true } } }
    var backgroundOpacity: CGFloat = 1 { didSet { if oldValue != backgroundOpacity { needsDisplay = true } } }
    var mode: OverlayMode = .floating { didSet {
        needsLayout = true; needsDisplay = true; window?.invalidateCursorRects(for:self)
        if oldValue != mode {
            marqueeBegan = ProcessInfo.processInfo.systemUptime
            styleToolbarButtons()
        }
    } }
    var topInset: CGFloat = 0
    var notchWidth: CGFloat = 0
    var compactLyricsHidden = false { didSet {
        needsDisplay = true
        if oldValue && !compactLyricsHidden { marqueeBegan = ProcessInfo.processInfo.systemUptime }
    } }
    var allowsDragging = true
    var onMenu: (() -> NSMenu)?
    var onContextMenu: (() -> NSMenu)?
    var onInteraction: ((Bool) -> Void)?
    var onActivate: (() -> Void)?
    var onInteractionEnd: (() -> Void)?
    var onCommand: ((MusicCommand) -> Void)?
    var onSeekPreview: ((Double) -> Void)?
    var onSeek: ((Double) -> Void)?
    var onScrubState: ((Bool) -> Void)?
    var onSettings: (() -> Void)?
    var onFloatingSettings: ((NSView) -> Void)?
    var floatingHovered = false { didSet { if oldValue != floatingHovered { updateFloatingToolbar() } } }
    var floatingLocked = false { didSet {
        if floatingLocked { floatingHovered = false; floatingInteraction = false }
        updateFloatingToolbar()
    } }
    var onToggleFloatingLock: (() -> Void)?
    private var floatingInteraction = false
    private var showsFloatingToolbar: Bool { mode == .floating && !floatingLocked && (floatingHovered || floatingInteraction) }
    private let back = TransportButton()
    private let play = TransportButton()
    private let forward = TransportButton()
    private let gear = TransportButton()
    private let lockButton = TransportButton()
    private let menuButton = TransportButton()
    private let seek = SeekSlider()
    private let favorite = TransportButton()
    private let searchButton = TransportButton()
    private let songLink = SongLinkButton()
    private var marqueeBegan = ProcessInfo.processInfo.systemUptime
    private var marqueeTimer:Timer?
    private var needsMarquee = false
    var previewMarqueeElapsed:Double?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        setAccessibilityRole(.group)
        songLink.title = ""; songLink.isBordered = false
        songLink.setAccessibilityLabel("打开 Apple Music 歌词")
        songLink.toolTip = "打开 Apple Music 歌词"
        songLink.target = self; songLink.action = #selector(openMusicLyrics)
        addSubview(songLink)
        for (button, symbol, label, tag) in [(back,"backward.fill","上一首",0),(play,"play.fill","播放",1),(forward,"forward.fill","下一首",2)] {
            button.isBordered = false; button.imagePosition = .imageOnly
            button.contentTintColor = .white
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.setAccessibilityLabel(label); button.toolTip = label
            button.target = self; button.action = #selector(transport(_:)); button.tag = tag
            button.setButtonType(.momentaryChange); addSubview(button)
        }
        for (button,symbol,label,selector) in [(gear,"gearshape.fill","歌词外观设置",#selector(settings)),(menuButton,"line.3.horizontal","歌词菜单",#selector(showMenu))] {
            button.isBordered = false; button.imagePosition = .imageOnly; button.contentTintColor = .white.withAlphaComponent(0.7)
            button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:label)
            button.setAccessibilityLabel(label); button.toolTip = label; button.target = self; button.action = selector; addSubview(button)
        }
        for (button,symbol,label,action) in [(favorite,"heart","喜欢当前歌曲",#selector(toggleFavorite)),(searchButton,"magnifyingglass","搜索与选择歌词",#selector(searchLyrics))] {
            button.isBordered = false; button.imagePosition = .imageOnly
            button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:label)
            button.setAccessibilityLabel(label); button.toolTip = label; button.contentTintColor = .white
            button.target = self; button.action = action; addSubview(button)
        }
        lockButton.isBordered = false
        lockButton.imagePosition = .imageOnly
        lockButton.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: "锁定悬浮歌词")
        lockButton.setAccessibilityLabel("锁定悬浮歌词")
        lockButton.toolTip = "锁定悬浮歌词"
        lockButton.target = self
        lockButton.action = #selector(toggleFloatingLock)
        addSubview(lockButton)
        seek.onTracking = { [weak self] tracking in self?.onInteraction?(tracking); self?.onScrubState?(tracking) }
        seek.onPreview = { [weak self] value in self?.onSeekPreview?(value) }
        seek.onCommit = { [weak self] value in self?.onSeek?(value) }
        addSubview(seek)
        let timer = Timer(timeInterval:1.0/30,repeats:true) { [weak self] _ in
            guard let self, self.mode == .compact, !self.compactLyricsHidden,
                  self.window?.isVisible == true, self.needsMarquee else { return }
            self.needsDisplay = true
        }
        marqueeTimer = timer; RunLoop.main.add(timer,forMode:.common)
        styleToolbarButtons()
    }
    deinit { marqueeTimer?.invalidate() }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func transport(_ sender: NSButton) {
        onCommand?(sender.tag == 0 ? .previous : sender.tag == 1 ? .playPause : .next)
    }
    @objc private func toggleFloatingLock() { onToggleFloatingLock?() }
    @objc private func toggleFavorite() { onFavorite?() }
    @objc private func searchLyrics() { onSearch?() }
    @objc private func openMusicLyrics() { onOpenMusicLyrics?() }
    @objc private func settings() {
        guard mode == .floating, let onFloatingSettings else { onSettings?(); return }
        setInteraction(true)
        onFloatingSettings(gear)
    }
    func closeFloatingSettings() { setInteraction(false) }
    @objc private func showMenu() {
        onInteraction?(true)
        onMenu?().popUp(positioning:nil,at:NSPoint(x:12,y:bounds.height-28),in:self)
        onInteraction?(false)
    }
    private func updateControls() {
        play.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill", accessibilityDescription: playing ? "暂停" : "播放")
        play.setAccessibilityLabel(playing ? "暂停" : "播放"); play.toolTip = playing ? "暂停" : "播放"
        for button in [back,play,forward] { button.isEnabled = controlsEnabled }
        seek.isEnabled = seekEnabled && duration > 0
        let liked = favorited == true
        favorite.image = NSImage(systemSymbolName:liked ? "heart.fill" : "heart",accessibilityDescription:liked ? "取消喜欢当前歌曲" : "喜欢当前歌曲")
        favorite.contentTintColor = liked ? .systemPink : (mode == .floating ? .labelColor : .white)
        favorite.isEnabled = favoriteEnabled
        favorite.setAccessibilityLabel(liked ? "取消喜欢当前歌曲" : "喜欢当前歌曲")
        favorite.toolTip = favoriteFailure ?? (favorited == nil ? "当前歌曲暂不支持读取喜欢状态" : (liked ? "取消喜欢当前歌曲" : "喜欢当前歌曲"))
        favorite.setAccessibilityHelp(favoriteFailure)
        searchButton.isEnabled = searchEnabled
        songLink.isEnabled = controlsEnabled
    }

    private func styleToolbarButtons() {
        let floating = mode == .floating
        let config: NSImage.SymbolConfiguration? = floating ? .init(pointSize: 10, weight: .medium) : nil
        for button in [back, play, forward, favorite, gear, lockButton] { button.symbolConfiguration = config }
        for button in [back, play, forward] { button.contentTintColor = floating ? .labelColor : .white }
        lockButton.contentTintColor = .labelColor
        gear.contentTintColor = floating ? .secondaryLabelColor : .white.withAlphaComponent(0.7)
        gear.image = NSImage(systemSymbolName: floating ? "gearshape" : "gearshape.fill", accessibilityDescription: "歌词外观设置")
        updateControls()
    }

    private func updateFloatingToolbar() {
        needsLayout = true
        needsDisplay = true
    }

    private func setInteraction(_ active: Bool) {
        if mode == .floating {
            floatingInteraction = active
            if !active, let window {
                floatingHovered = window.isVisible && !window.ignoresMouseEvents && containsFloatingPointer(NSEvent.mouseLocation)
            }
            updateFloatingToolbar()
        }
        onInteraction?(active)
    }

    private var floatingToolbar: NSRect {
        NSRect(x: (bounds.width - 159) / 2, y: bounds.height - 27, width: 159, height: 22)
    }

    private var floatingLyricFont: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }
    private var floatingLyricArea: NSRect { NSRect(x: 12, y: 7, width: max(0, bounds.width - 24), height: max(0, bounds.height - 42)) }

    var floatingLockFrame: NSRect {
        NSRect(x: floatingToolbar.maxX - 30, y: floatingToolbar.minY, width: 25, height: floatingToolbar.height)
    }

    private func floatingLyricRows(in area: NSRect) -> (font: NSFont, rows: [String]) {
        let text = oneLine(current)
        var font = floatingLyricFont
        while area.width > 0 {
            let attributes: [NSAttributedString.Key: Any] = [.font: font]
            if (text as NSString).size(withAttributes: attributes).width <= area.width { return (font, [text]) }
            let attributed = NSAttributedString(string: text, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let split = CTTypesetterSuggestLineBreak(typesetter, 0, area.width)
            if split > 0, split < attributed.length {
                let raw = text as NSString
                let first = raw.substring(to: split).trimmingCharacters(in: .whitespaces)
                let second = raw.substring(from: split).trimmingCharacters(in: .whitespaces)
                if (second as NSString).size(withAttributes: attributes).width <= area.width { return (font, [first, second]) }
            }
            guard font.pointSize > 1 else { break }
            font = .systemFont(ofSize: max(1, font.pointSize * 0.85), weight: .semibold)
        }
        return (font, [text])
    }

    func containsFloatingPointer(_ screenPoint: NSPoint) -> Bool {
        guard let window else { return false }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let area = floatingLyricArea
        let layout = floatingLyricRows(in: area)
        let sizes = layout.rows.map { ($0 as NSString).size(withAttributes: [.font: layout.font]) }
        let width = min(area.width, sizes.map(\.width).max() ?? 0)
        let height = sizes.reduce(0) { $0 + ceil($1.height) }
        let lyric = NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height).insetBy(dx: -17, dy: -9)
        let target = showsFloatingToolbar ? lyric.union(floatingToolbar.insetBy(dx: -5, dy: -3)) : lyric
        return target.contains(point)
    }

    override func layout() {
        super.layout()
        for button in [back, play, forward, favorite] {
            button.isHidden = mode != .expanded && !showsFloatingToolbar
        }
        gear.isHidden = mode != .expanded && !showsFloatingToolbar
        lockButton.isHidden = !showsFloatingToolbar
        menuButton.isHidden = mode != .expanded
        seek.isHidden = mode != .expanded
        searchButton.isHidden = mode != .expanded
        songLink.isHidden = mode != .expanded
        if mode == .floating {
            lockButton.frame = floatingLockFrame
            let toolbar = floatingToolbar
            for (index, button) in [back, play, forward, favorite, gear].enumerated() {
                button.frame = NSRect(x: toolbar.minX + 4 + CGFloat(index) * 25, y: toolbar.minY, width: 25, height: toolbar.height)
            }
            return
        }
        let middle = expandedMiddle
        songLink.frame = NSRect(x:middle.minX,y:bounds.height-topInset-74,width:middle.width-32,height:47)
        back.frame = NSRect(x: middle.midX-70,y:14,width:36,height:32)
        play.frame = NSRect(x: middle.midX-18,y:12,width:36,height:36)
        forward.frame = NSRect(x: middle.midX+34,y:14,width:36,height:32)
        seek.frame = NSRect(x:middle.minX,y:72,width:middle.width,height:20)
        gear.frame = NSRect(x:bounds.width-32,y:bounds.height-26,width:20,height:20)
        menuButton.frame = NSRect(x:12,y:bounds.height-26,width:20,height:20)
        favorite.frame = NSRect(x:middle.maxX-25,y:bounds.height-topInset-59,width:26,height:26)
        searchButton.frame = NSRect(x:bounds.width-36,y:4,width:24,height:22)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { mode == .floating }
    override func mouseDown(with event: NSEvent) {
        guard !floatingLocked, let window else { return }
        let origin = window.convertPoint(toScreen:event.locationInWindow), start = window.frame
        var moved = false
        setInteraction(true)
        while let drag = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if drag.type == .leftMouseUp { break }
            let pointer = window.convertPoint(toScreen:drag.locationInWindow)
            let dx = pointer.x-origin.x, dy = pointer.y-origin.y
            guard moved || abs(dx)+abs(dy) > 4 else { continue }
            moved = true
            if !allowsDragging { continue }
            window.setFrameOrigin(NSPoint(x: start.minX+dx, y: start.minY+dy))
        }
        setInteraction(false)
        if moved { onInteractionEnd?() }
        else if mode == .compact { onActivate?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        guard !floatingLocked else { return }
        setInteraction(true)
        if let menu = (onContextMenu ?? onMenu)?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        setInteraction(false)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.clear.setFill(); bounds.fill(using:.copy)
        if mode == .floating {
            drawFloating()
            return
        }
        if backgroundOpacity > 0 {
            let r: CGFloat = mode == .compact ? 14 : 28
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0,y: bounds.height)); path.line(to: NSPoint(x: bounds.width,y: bounds.height))
            path.line(to: NSPoint(x: bounds.width,y: r))
            path.curve(to: NSPoint(x: bounds.width-r,y: 0), controlPoint1: NSPoint(x: bounds.width,y: 0), controlPoint2: NSPoint(x: bounds.width,y: 0))
            path.line(to: NSPoint(x: r,y: 0))
            path.curve(to: NSPoint(x: 0,y: r), controlPoint1: .zero, controlPoint2: .zero)
            path.close()
            NSColor.black.withAlphaComponent(backgroundOpacity).setFill()
            path.fill()
        }
        if mode == .compact {
            drawCompact()
        } else { drawExpanded() }
    }
    private func drawFloating() {
        if showsFloatingToolbar {
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            let path = NSBezierPath(roundedRect: floatingToolbar, xRadius: 7, yRadius: 7)
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
        drawFloatingLyric(in: floatingLyricArea)
    }
    private func drawFloatingLyric(in area: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(lyricOpacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer {
            context.endTransparencyLayer()
            context.restoreGState()
        }
        context.clip(to: area.insetBy(dx: -2, dy: -2))
        let layout = floatingLyricRows(in: area)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        let pendingColor = lineProgress == nil ? lyricColor : (lyricColor.blended(withFraction: 0.62, of: .white) ?? .white)
        let attributes: [NSAttributedString.Key: Any] = [.font: layout.font, .foregroundColor: pendingColor, .shadow: shadow]
        let rows = layout.rows.map { NSAttributedString(string: $0, attributes: attributes) }
        let sizes = rows.map { $0.size() }
        let accent = lyricColor == .white ? NSColor(srgbRed: 0.39, green: 0.91, blue: 0.81, alpha: 1) : lyricColor
        var y = area.midY + sizes.reduce(0) { $0 + ceil($1.height) } / 2
        var highlight = sizes.reduce(0) { $0 + $1.width } * (lineProgress ?? 0)
        for (row, size) in zip(rows, sizes) {
            let height = ceil(size.height)
            y -= height
            let point = NSPoint(x: area.midX - size.width / 2, y: y)
            row.draw(at: point)
            if highlight > 0 {
                context.saveGState()
                context.clip(to: NSRect(origin: point, size: NSSize(width: min(size.width, highlight) + 0.5, height: height)))
                NSAttributedString(string: row.string, attributes: [.font: layout.font, .foregroundColor: accent]).draw(at: point)
                context.restoreGState()
                highlight -= size.width
            }
        }
    }

    private func drawArtwork(in art:NSRect, radius:CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: art,xRadius: radius,yRadius: radius).addClip()
        if let artwork { artwork.draw(in: art,from: .zero,operation: .sourceOver,fraction: 1) }
        else {
            NSColor(calibratedWhite: 0.13,alpha: 1).setFill(); art.fill()
            text("♫",rect: art,size: art.height*0.4,color: .white.withAlphaComponent(0.65),alignment: .center)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawCompact() {
        let rowHeight = max(28,topInset), center = bounds.height-rowHeight/2
        drawArtwork(in:NSRect(x:7,y:center-9,width:18,height:18),radius:4)
        let time = playing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? ProcessInfo.processInfo.systemUptime : 0
        lyricColor.withAlphaComponent(playing ? 0.9 : 0.35).setFill()
        for i in 0..<4 {
            let h:CGFloat = playing ? CGFloat(5+abs(sin(time*4+Double(i)*1.3))*10) : 3
            NSBezierPath(roundedRect:NSRect(x:bounds.width-23+CGFloat(i)*4,y:center-h/2,width:2,height:h),xRadius:1,yRadius:1).fill()
        }
        if !compactLyricsHidden { drawCompactLyric(in:NSRect(x:10,y:4,width:bounds.width-20,height:22)) }
    }
    private func drawCompactLyric(in rect:NSRect) {
        let line = NSAttributedString(string:oneLine(current),attributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:lyricColor])
        let size = line.size()
        needsMarquee = size.width > rect.width
        let elapsed = previewMarqueeElapsed ?? (ProcessInfo.processInfo.systemUptime-marqueeBegan)
        let offset = LyricMarquee.offset(elapsed:elapsed,textWidth:size.width,viewportWidth:rect.width)
        let x = needsMarquee ? rect.minX-offset : rect.midX-size.width/2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        line.draw(at:NSPoint(x:x,y:rect.midY-size.height/2))
        NSGraphicsContext.restoreGraphicsState()
    }
    private var expandedMiddle:NSRect { NSRect(x:170,y:0,width:max(100,bounds.width*0.30),height:184) }
    private func drawExpanded() {
        let top = bounds.height-topInset
        drawArtwork(in:NSRect(x:20,y:top-158,width:132,height:132),radius:12)
        let middle = expandedMiddle
        text(songTitle,rect:NSRect(x:middle.minX,y:top-51,width:middle.width-32,height:22),size:13,color:.white,weight:.semibold)
        text(artist,rect:NSRect(x:middle.minX,y:top-72,width:middle.width-32,height:20),size:12,color:.white.withAlphaComponent(0.55))
        text(AppController.time(position),rect:NSRect(x:middle.minX,y:54,width:60,height:17),size:10,color:.white.withAlphaComponent(0.5))
        text(AppController.time(duration),rect:NSRect(x:middle.maxX-60,y:54,width:60,height:17),size:10,color:.white.withAlphaComponent(0.5),alignment:.right)
        let x = middle.maxX+28, width = bounds.width-x-24
        wrapped(previous,rect:NSRect(x:x,y:top-56,width:width,height:38),size:14,color:.white.withAlphaComponent(0.43))
        wrapped(current,rect:NSRect(x:x,y:top-112,width:width,height:50),size:16,color:lyricColor,weight:.semibold)
        wrapped(next,rect:NSRect(x:x,y:top-156,width:width,height:38),size:14,color:.white.withAlphaComponent(0.58))
    }
    private func wrapped(_ value:String,rect:NSRect,size:CGFloat,color:NSColor,weight:NSFont.Weight = .medium) {
        guard rect.width > 0, rect.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byWordWrapping
        let content = value.components(separatedBy:.newlines).filter { !$0.isEmpty }.joined(separator:" ")
        let layout = NSLayoutManager()
        var pointSize = size
        var drawingHeight:CGFloat = rect.height
        var text:NSAttributedString
        var measured:NSRect
        repeat {
            let font = NSFont.systemFont(ofSize:pointSize,weight:weight)
            text = NSAttributedString(string:content,attributes:[.font:font,.foregroundColor:color,.paragraphStyle:paragraph])
            measured = text.boundingRect(with:NSSize(width:rect.width,height:10000),options:[.usesLineFragmentOrigin,.usesFontLeading])
            let lineHeight = layout.defaultLineHeight(for:font)
            drawingHeight = min(rect.height,ceil(lineHeight*2))
            if measured.height <= drawingHeight+0.5 || pointSize <= 8 { break }
            pointSize -= 0.5
        } while true
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:rect).addClip()
        let height = min(ceil(measured.height),drawingHeight)
        text.draw(with:NSRect(x:rect.minX,y:rect.midY-height/2,width:rect.width,height:height),options:[.usesLineFragmentOrigin,.usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    private func oneLine(_ value: String) -> String { value.components(separatedBy: .newlines).first ?? value }
    private func text(_ value: String, rect: NSRect, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular, alignment: NSTextAlignment = .left) {
        guard rect.width > 0, rect.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment; paragraph.lineBreakMode = .byTruncatingTail
        let value = NSAttributedString(string: value,attributes: [.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:paragraph])
        let h = min(rect.height,ceil(value.size().height))
        value.draw(with: NSRect(x:rect.minX,y:rect.midY-h/2,width:rect.width,height:h),options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine])
    }
    func renderPNG(to url: URL) throws {
        layoutSubtreeIfNeeded()
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds,to: bitmap)
        if let data = bitmap.representation(using:.png,properties:[:]) { try data.write(to:url) }
    }
    func mirrorPlayback(from other:OverlayView) {
        title = other.title; songTitle = other.songTitle; artist = other.artist
        previous2 = other.previous2; previous = other.previous; current = other.current
        next = other.next; next2 = other.next2; clock = other.clock
        playing = other.playing; controlsEnabled = other.controlsEnabled
        seekEnabled = other.seekEnabled
        favorited = other.favorited; favoriteEnabled = other.favoriteEnabled; searchEnabled = other.searchEnabled
        favoriteFailure = other.favoriteFailure
        duration = other.duration; position = other.position
        if artwork !== other.artwork { artwork = other.artwork }
        lyricColor = other.lyricColor
    }
}
