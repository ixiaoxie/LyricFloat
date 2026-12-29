import AppKit
import UniformTypeIdentifiers
import LyricCore
import LyricFollowSupport

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let bridge = MusicBridge()
    let lyrics = LyricsService()
    let musicFollow = MusicFollowController()
    let lyricsNavigator = MusicLyricsNavigator()
    var navigationStatus = ""
    private var started = false
    let view = OverlayView(frame: NSRect(x:0,y:0,width:760,height:164))
    var panel: LyricPanel!
    var windows: WindowCoordinator!
    var commandPending = false
    var lastCommand = ""
    var commandCount = 0
    var seekPending = false
    var seekPosition: Double?
    var scrubTrackKey: String?
    var scrubActive = false
    var appearance: AppearanceSettingsController?
    private var floatingSettings: FloatingLyricSettings?
    var lyricSearch:LyricSearchWindow?
    var favorited:Bool?
    var favoritePending = false
    private var favoriteFailure: String?
    private static let artworkRetryDelays: [TimeInterval] = [0.5, 0.75, 1, 1.5, 2, 3, 5, 8]
    private final class CachedCover {
        let image: NSImage
        let fromCatalog: Bool

        init(image: NSImage, fromCatalog: Bool) {
            self.image = image
            self.fromCatalog = fromCatalog
        }
    }
    private let artworkCache = NSCache<NSString, CachedCover>()
    private var catalogConfirmed = false
    private var catalogTask: Task<Void, Never>?
    private var localArtworkStatus = "waiting"
    private var artworkStatus = "idle"
    private var catalogRetryDelay = 2.0
    private var nextCatalogAttempt = 0.0
    private var artworkHistory = AlbumArtworkHistory()
    private var artworkFingerprint: Data?
    private var artworkRecheckUntil = 0.0
    var artworkTheme = NSColor.white
    var artworkToken = UUID()
    var artworkAttempts = 0
    var artworkPending = false
    var nextArtworkAttempt = 0.0
    var status: NSStatusItem!
    var pollTimer: Timer?
    var renderTimer: Timer?
    var track: MusicTrack?
    var sample: PlaybackSample?
    var document: LyricDocument?
    var source = ""
    var message = "等待 Apple Music"
    var connectionError: Error?
    var fetchTask: Task<Void, Never>?
    private var nextLyricRetry: Double?
    var generation = UUID()
    var nextPoll = 0.0
    var lastDiagnostic = 0.0
    var locked = false
    var demo = false
    var demoStarted = 0.0
    let defaults = UserDefaults.standard
    var offset: Double {
        get { track.map { defaults.double(forKey: "offset." + $0.key) } ?? 0 }
        set { if let track { defaults.set(newValue,forKey:"offset." + track.key) } }
    }
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricFloat",isDirectory:true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = CommandLine.arguments.firstIndex(of:"--music-follow-session") {
            guard CommandLine.arguments.count > index+1, FollowStore.enabled,
                  FollowStore.session == CommandLine.arguments[index+1] else { NSApp.terminate(nil); return }
        }
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.youhao.LyricFloat").count > 1 {
            NSApp.terminate(nil); return
        }
        NSApp.setActivationPolicy(.accessory)
        started = true
        musicFollow.onMusicExit = { [weak self] in self?.quit() }
        musicFollow.onChange = { [weak self] in self?.appearance?.refreshFollow() }
        musicFollow.start()
        defaults.register(defaults:["lyricColor":"white","windowOpacity":1.0,"backgroundOpacity":1.0,"fontSize":32.0])
        panel = LyricPanel(contentRect:view.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = "浮光歌词"
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.contentView = view
        view.fontSize = CGFloat(FloatingLyricAppearance.fontSize(in: defaults))
        view.onCommand = { [weak self] command in self?.control(command) }
        view.onSettings = { [weak self] in self?.showAppearance() }
        view.onToggleFloatingLock = { [weak self] in self?.toggleLock() }
        view.onQuickAdjust = { [weak self] anchor, point in self?.showQuickAdjust(from: anchor, at: point) }
        view.onFavorite = { [weak self] in self?.toggleFavorite() }
        view.onSearch = { [weak self] in self?.showLyricSearch() }
        view.onOpenMusicLyrics = { [weak self] in self?.openMusicLyrics() }
        view.onSeekPreview = { [weak self] position in
            guard let self, self.scrubTrackKey == self.track?.key else { return }
            self.seekPosition = position; self.render()
        }
        view.onScrubState = { [weak self] active in
            guard let self else { return }
            self.scrubActive = active
            if active { self.scrubTrackKey = self.track?.key }
        }
        view.onSeek = { [weak self] position in self?.seek(to:position) }
        resetPosition(save:false)
        windows = WindowCoordinator(panel:panel,view:view,defaults:defaults)
        let island = windows.islandView
        island.onCommand = view.onCommand; island.onSettings = view.onSettings
        island.onQuickAdjust = view.onQuickAdjust
        island.onFavorite = view.onFavorite; island.onSearch = view.onSearch
        island.onOpenMusicLyrics = view.onOpenMusicLyrics
        island.onSeekPreview = view.onSeekPreview; island.onScrubState = view.onScrubState; island.onSeek = view.onSeek
        applyAppearance()
        panel.delegate = self
        locked = defaults.bool(forKey:"locked"); windows.setFloatingLocked(locked)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName:"text.quote",accessibilityDescription:"浮光歌词")
        status.button?.target = self; status.button?.action = #selector(openMenu)
        windows.syncVisibility()
        pollTimer = Timer.scheduledTimer(withTimeInterval:0.75,repeats:true) { [weak self] _ in self?.poll() }
        renderTimer = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { [weak self] _ in self?.render() }
        if let pollTimer { RunLoop.main.add(pollTimer,forMode:.common) }
        if let renderTimer { RunLoop.main.add(renderTimer,forMode:.common) }
        poll(); render()
    }
    func poll() {
        guard !demo, ProcessInfo.processInfo.systemUptime >= nextPoll else { return }
        bridge.poll { [weak self] result in
            guard let self, !self.demo, !self.seekPending else { return }
            switch result {
            case .success(let state):
                if state.state == "closed" || state.state == "stopped" {
                    self.connectionError = nil
                    self.clearTrack()
                    self.message = state.state == "closed" ? "打开 Apple Music，播放一首歌" : "等待 Apple Music 播放"
                    return
                }
                guard let newTrack = state.track, let position = state.position else {
                    self.connectionError = MusicError.unavailable("Music 暂未返回完整的播放信息，正在自动重试。")
                    self.render()
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                self.connectionError = nil
                self.sample = .init(position:position,playing:state.state == "playing",capturedAt:now,duration:newTrack.duration)
                if newTrack.key != self.track?.key {
                    self.favorited = state.favorited
                    self.favoriteFailure = nil
                    self.seekPosition = nil
                    if !self.scrubActive { self.scrubTrackKey = nil }
                    self.track = newTrack; self.document = nil; self.source = ""
                    self.resetArtwork()
                    self.loadLyrics()
                } else if self.document == nil, let retry = self.nextLyricRetry, now >= retry {
                    self.loadLyrics()
                }
                if !self.favoritePending { self.favorited = state.favorited }
                self.loadArtworkIfNeeded()
            case .failure(let error):
                self.connectionError = error
                if case MusicError.automationDenied = error {
                    self.nextPoll = ProcessInfo.processInfo.systemUptime + 8
                } else {
                    self.nextPoll = ProcessInfo.processInfo.systemUptime + 0.75
                }
            }
            self.render()
        }
    }
    func clearTrack() {
        if track != nil { fetchTask?.cancel(); generation = UUID() }
        track = nil; sample = nil; document = nil; source = ""; favorited = nil
        favoriteFailure = nil
        nextLyricRetry = nil
        resetArtwork()
        seekPosition = nil; scrubTrackKey = nil
    }

    private func resetArtwork() {
        catalogTask?.cancel()
        catalogTask = nil
        nextCatalogAttempt = 0
        let cached = track.flatMap { artworkCache.object(forKey: $0.key as NSString) }
        let sample = cached.flatMap { ArtworkPalette.sample($0.image) }
        catalogConfirmed = cached?.fromCatalog == true
        catalogRetryDelay = 2
        localArtworkStatus = "waiting"
        artworkStatus = cached == nil ? "waiting" : "cache"
        view.artwork = cached?.image
        artworkTheme = sample?.color ?? .white
        artworkFingerprint = sample?.fingerprint
        artworkToken = UUID()
        artworkAttempts = 0
        nextArtworkAttempt = 0
        artworkRecheckUntil = 0
        applyAppearance()
    }

    func loadArtworkIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !demo, let track, !catalogConfirmed, !artworkPending, now >= nextArtworkAttempt else { return }
        artworkPending = true
        let expected = artworkToken
        bridge.artwork(for:track) { [weak self] data in
            guard let self else { return }
            self.artworkPending = false
            guard self.artworkToken == expected, self.track?.key == track.key, !self.demo else {
                self.loadArtworkIfNeeded()
                return
            }

            guard !self.catalogConfirmed else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let image = data.flatMap { NSImage(data: $0) }
            let artwork = image.flatMap(ArtworkPalette.sample)
            guard let image, let artwork,
                  self.artworkHistory.accept(artwork.fingerprint, forTrack: track.key, album: track.artworkAlbum) else {
                if data == nil { self.localArtworkStatus = "unavailable" }
                else if artwork == nil { self.localArtworkStatus = "invalid image" }
                else { self.localArtworkStatus = "stale image" }
                self.loadCatalogArtworkIfNeeded(for: track)
                let delay = Self.artworkRetryDelays[self.artworkAttempts]
                self.artworkAttempts = min(self.artworkAttempts + 1, Self.artworkRetryDelays.count - 1)
                self.nextArtworkAttempt = now + delay
                return
            }

            self.localArtworkStatus = "accepted"
            // A cover with no history may still be stale. Poll more often after
            // the first image and keep checking at a low rate for late updates.
            if self.artworkFingerprint == nil { self.artworkRecheckUntil = now + 4 }
            self.artworkAttempts = 0
            self.nextArtworkAttempt = now + (now < self.artworkRecheckUntil ? 1.5 : 15)
            guard self.artworkFingerprint != artwork.fingerprint else { return }
            self.artworkStatus = "music"
            self.displayArtwork(image, sample: artwork, for: track)
        }
    }

    private func loadCatalogArtworkIfNeeded(for track: MusicTrack) {
        guard view.artwork == nil, catalogTask == nil,
              ProcessInfo.processInfo.systemUptime >= nextCatalogAttempt else { return }
        let expected = artworkToken
        artworkStatus = "searching"
        catalogTask = Task { @MainActor [weak self] in
            let result: Result<Data?, Error>
            do { result = .success(try await CatalogArtwork.fetch(for: track)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self, self.artworkToken == expected,
                  self.track?.key == track.key, !self.demo else { return }
            self.catalogTask = nil
            // A local read can finish during a lookup. Keep it on failure, but
            // give the exact catalog match priority over unverified Music bytes.
            if self.view.artwork != nil {
                guard case .success(.some) = result else { return }
            }
            self.nextCatalogAttempt = ProcessInfo.processInfo.systemUptime + self.catalogRetryDelay
            self.catalogRetryDelay = min(60, self.catalogRetryDelay * 3)
            switch result {
            case .failure(let error):
                self.artworkStatus = "request failed: \((error as NSError).code)"
                return
            case .success(nil):
                self.artworkStatus = "no match"
                return
            case .success(let bytes?):
                guard let image = NSImage(data: bytes), let sample = ArtworkPalette.sample(image) else {
                    self.artworkStatus = "invalid image"
                    return
                }
                self.catalogConfirmed = true
                self.artworkHistory.record(sample.fingerprint, forTrack: track.key, album: track.artworkAlbum)
                self.artworkStatus = "catalog"
                self.displayArtwork(image, sample: sample, for: track)
            }
        }
    }

    private func displayArtwork(_ image: NSImage, sample: (fingerprint: Data, color: NSColor), for track: MusicTrack) {
        artworkCache.countLimit = 12
        artworkCache.setObject(CachedCover(image: image, fromCatalog: catalogConfirmed), forKey: track.key as NSString)
        artworkFingerprint = sample.fingerprint
        view.artwork = image
        artworkTheme = sample.color
        applyAppearance()
    }

    func loadLyrics(refresh: Bool = false) {
        guard let track else { return }
        fetchTask?.cancel()
        nextLyricRetry = nil
        generation = UUID(); let expected = generation
        document = nil; message = "正在匹配同步歌词…"
        fetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.lyrics.load(for:track,refresh:refresh)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.generation == expected && self.track?.key == track.key else { return }
                    self.document = result.document; self.source = result.source; self.message = ""
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.generation == expected else { return }
                    self.message = error.localizedDescription
                    if case LyricsError.temporarilyUnavailable = error {
                        self.nextLyricRetry = ProcessInfo.processInfo.systemUptime + 30
                    }
                }
            }
        }
    }
    func render() {
        let now = ProcessInfo.processInfo.systemUptime
        let position = seekPosition ?? (demo ? (now - demoStarted).truncatingRemainder(dividingBy:20) : sample?.projected(at:now) ?? 0)
        let stale = !demo && sample.map { now - $0.capturedAt > 2.5 } == true
        view.playing = sample?.playing == true && !stale
        let automationDenied: Bool
        if case MusicError.automationDenied? = connectionError { automationDenied = true } else { automationDenied = false }
        view.controlsEnabled = track != nil && !demo && !commandPending && !seekPending && !automationDenied
        view.seekEnabled = view.controlsEnabled && !stale && connectionError == nil
        view.favorited = favorited
        view.favoriteFailure = favoriteFailure
        view.favoriteEnabled = view.seekEnabled && !favoritePending && favorited != nil
        view.searchEnabled = track != nil && !demo
        view.title = track.map { "\($0.title)  ·  \($0.artist)" } ?? "浮光歌词 · APPLE MUSIC"
        view.songTitle = track?.title ?? "Apple Music"; view.artist = track?.artist ?? ""
        view.duration = track?.duration ?? 0; view.position = position
        view.clock = sample.map { "\(demo ? "演示" : stale ? "连接中" : $0.playing ? "播放中" : "已暂停")  \(Self.time(position))" } ?? ""
        let showConnectionError = connectionError != nil
            && (automationDenied || sample.map { now - $0.capturedAt > 5 } ?? true)
        if showConnectionError {
            view.lineProgress = nil
            view.previous = ""; view.previous2 = ""; view.next2 = ""
            view.current = automationDenied ? "需要 Music 自动化权限" : "正在重新连接 Music…"
            view.next = connectionError?.localizedDescription ?? ""
        } else if let document, !document.lines.isEmpty {
            let lyricPosition = position + offset
            let index = document.lineIndex(at: lyricPosition)
            let inferredBreak = index.map { document.isInferredInstrumental(at: lyricPosition, index: $0, duration: view.duration) } ?? false
            view.lineProgress = inferredBreak ? nil : document.lineProgress(at: lyricPosition, index: index, duration: view.duration)
            view.previous = index.flatMap { $0 > 0 ? document.lines[..<$0].last(where: { !$0.text.isEmpty })?.text : nil } ?? ""
            view.previous2 = index.flatMap { $0 > 1 ? document.lines[..<$0].filter { !$0.text.isEmpty }.dropLast().last?.text : nil } ?? ""
            view.current = index.map { inferredBreak || document.lines[$0].text.isEmpty ? "♪ 间奏" : document.lines[$0].text } ?? "♪ 前奏"
            view.next = document.lines.dropFirst((index ?? -1) + 1).first(where: { !$0.text.isEmpty })?.text.replacingOccurrences(of:"\n",with:" · ") ?? "♪"
            view.next2 = document.lines.dropFirst((index ?? -1)+1).filter { !$0.text.isEmpty }.dropFirst().first?.text ?? ""
        } else {
            view.lineProgress = nil
            view.previous = ""; view.previous2 = ""; view.next2 = ""
            view.current = connectionError == nil ? (track == nil ? "等待 Apple Music" : "\(message.contains("正在") ? "正在寻找歌词…" : "暂无同步歌词")") : "等待连接 Music"
            view.next = connectionError?.localizedDescription ?? message
        }
        status.button?.toolTip = "浮光歌词 · " + (track?.title ?? "等待播放")
        windows.islandView.mirrorPlayback(from:view)
        windows.setHasTrack(track != nil)
        floatingSettings?.updateTiming(track == nil ? nil : offset)
        if now - lastDiagnostic >= 1 {
            lastDiagnostic = now
            var state: [String:Any] = ["updatedAt":ISO8601DateFormatter().string(from:Date()),"mode":demo ? "demo" : "music","track":track?.title ?? "","artist":track?.artist ?? "","position":position,"playing":view.playing,"stale":stale,"lineIndex":document?.lineIndex(at:position + offset) ?? -1,"lineCount":document?.lines.count ?? 0,"source":source,"status":connectionError?.localizedDescription ?? message,"windowVisible":panel.isVisible || windows.islandPanel.isVisible,"locked":locked,"windowMode":view.mode.rawValue,"windowFrame":NSStringFromRect(panel.frame),"floatingFrame":NSStringFromRect(windows.floatingFrame),"hasArtwork":view.artwork != nil,"lastCommand":lastCommand,"commandCount":commandCount,"seekPending":seekPending,"lyricColor":defaults.string(forKey:"lyricColor") ?? "white","windowOpacity":panel.alphaValue,"backgroundOpacity":0,"lyricOpacity":view.lyricOpacity]
            state["localArtworkStatus"] = localArtworkStatus
            state["artworkStatus"] = artworkStatus
            state["islandHasArtwork"] = windows.islandView.artwork != nil
            state["floatingVisible"] = panel.isVisible; state["islandVisible"] = windows.islandPanel.isVisible
            state["islandMode"] = windows.islandView.mode.rawValue; state["islandFrame"] = NSStringFromRect(windows.islandPanel.frame)
            state["externalFullScreen"] = windows.externalFullScreen; state["compactLyricsHidden"] = windows.islandView.compactLyricsHidden
            state["fullScreenProbe"] = FullScreenMonitor.diagnostics
            state["favoriteState"] = favorited.map { $0 ? "liked" : "notLiked" } ?? "unavailable"
            state["followMusicRequested"] = musicFollow.requested
            state["followMusicActive"] = musicFollow.active
            state["followMusicStatus"] = musicFollow.statusText
            state["musicLyricsNavigation"] = navigationStatus
            state["favoritePending"] = favoritePending
            state["favoriteFailure"] = favoriteFailure
            if let c = view.lyricColor.usingColorSpace(.sRGB) { state["effectiveLyricColor"] = [c.redComponent,c.greenComponent,c.blueComponent] }
            try? FileManager.default.createDirectory(at:Self.support,withIntermediateDirectories:true)
            if let data = try? JSONSerialization.data(withJSONObject:state,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:Self.support.appendingPathComponent("status.json"),options:.atomic) }
        }
    }
    static func time(_ value:Double) -> String { let s = max(0,Int(value)); return String(format:"%d:%02d",s/60,s%60) }
    func seek(to position: Double) {
        guard let track, view.seekEnabled, position.isFinite,
              PlaybackSeek.permitsCommit(scrubbing:scrubActive,startedTrack:scrubTrackKey,currentTrack:track.key) else { seekPosition = nil; scrubTrackKey = nil; return }
        seekPending = true; seekPosition = position; lastCommand = "seek: pending"; commandCount += 1
        render()
        bridge.seek(to:position,track:track) { [weak self] result in
            guard let self else { return }
            self.seekPending = false; self.seekPosition = nil; self.scrubTrackKey = nil
            switch result {
            case .success(let snapshot):
                self.lastCommand = "seek: ok"
                if let position = snapshot.position, snapshot.track?.key == self.track?.key {
                    self.sample = .init(position:position,playing:snapshot.state == "playing",capturedAt:ProcessInfo.processInfo.systemUptime,duration:track.duration)
                }
            case .failure(let error): self.lastCommand = "seek: error"; self.connectionError = error
            }
            self.nextPoll = 0; self.poll(); self.render()
        }
    }
    private var selectedLyricTint: LyricTint {
        LyricTint(rawValue: defaults.string(forKey: "lyricColor") ?? "white") ?? .white
    }

    func applyAppearance() {
        let tint = selectedLyricTint
        view.lyricColor = tint == .automatic ? artworkTheme : tint.color
        view.lyricOpacity = CGFloat(FloatingLyricAppearance.opacity(in: defaults))
        view.fontSize = CGFloat(FloatingLyricAppearance.fontSize(in: defaults))
        windows?.refreshFloatingSize()
        windows?.islandView.backgroundOpacity = CGFloat(max(0, min(1, defaults.double(forKey: "backgroundOpacity"))))
        windows?.islandPanel.alphaValue = CGFloat(max(0.2, min(1, defaults.double(forKey: "windowOpacity"))))
        windows?.islandView.mirrorPlayback(from: view)
    }

    @objc func showAppearance() {
        if appearance == nil {
            appearance = AppearanceSettingsController(defaults: defaults, follow: musicFollow)
            appearance?.onChange = { [weak self] in
                guard let self else { return }
                self.applyAppearance()
                self.refreshFloatingAppearance()
                self.windows.refreshDisplayPreferences()
            }
            appearance?.onResetPosition = { [weak self] in self?.resetWindow() }
        }
        appearance?.present()
    }

    private func refreshFloatingAppearance() {
        floatingSettings?.updateAppearance(tint: selectedLyricTint, opacity: Double(view.lyricOpacity), font: Int(view.fontSize))
    }

    private func showQuickAdjust(from anchor: OverlayView, at point: NSPoint) {
        if floatingSettings == nil {
            let settings = FloatingLyricSettings()
            settings.onFloatingVisibilityChange = { [weak self] enabled in
                self?.windows.setFloatingEnabled(enabled)
            }
            settings.onIslandVisibilityChange = { [weak self] enabled in
                self?.windows.setIslandEnabled(enabled)
            }
            settings.onAppearanceChange = { [weak self] tint, opacity, font in
                guard let self else { return }
                self.defaults.set(tint.rawValue, forKey: "lyricColor")
                self.defaults.set(opacity, forKey: FloatingLyricAppearance.opacityKey)
                self.defaults.set(font, forKey: "fontSize")
                self.applyAppearance()
                self.appearance?.refreshAppearance()
            }
            settings.onTimingChange = { [weak self] segment in
                guard let self, self.track != nil else { return }
                switch segment {
                case 0: self.earlier()
                case 1: self.later()
                case 2: self.resetOffset()
                default: return
                }
                self.render()
            }
            floatingSettings = settings
        }
        refreshFloatingAppearance()
        floatingSettings?.updateTiming(track == nil ? nil : offset)
        floatingSettings?.present(from: anchor, at: point,
                                  floatingEnabled: windows.floatingEnabled, islandEnabled: windows.islandEnabled)
    }

    @objc func toggleFavorite() {
        guard let track, let favorited, view.favoriteEnabled else { return }
        favoriteFailure = nil
        favoritePending = true; render()
        bridge.setFavorite(!favorited,track:track) { [weak self] result in
            guard let self else { return }
            self.favoritePending = false
            guard self.track?.key == track.key else { self.nextPoll = 0; self.poll(); self.render(); return }
            switch result {
            case .success(let value): self.favorited = value; self.lastCommand = "favorite: ok"; self.commandCount += 1
            case .failure(let error):
                self.lastCommand = "favorite: error"
                self.favoriteFailure = error.localizedDescription
            }
            self.nextPoll = 0; self.poll(); self.render()
        }
    }
    @objc func showLyricSearch() {
        guard let track, !demo else { showMessage("请先在 Apple Music 选择一首歌曲。"); return }
        if lyricSearch == nil {
            let search = LyricSearchWindow(service:lyrics)
            search.currentTrackKey = { [weak self] in self?.track?.key }
            search.onImport = { [weak self] in self?.importLRC() }
            search.onApply = { [weak self] selectedTrack,result in
                guard let self, self.track?.key == selectedTrack.key else { return }
                self.fetchTask?.cancel(); self.generation = UUID()
                self.document = result.document; self.source = result.source; self.message = ""
                self.render()
                Task {
                    do { try await self.lyrics.save(result,for:selectedTrack) }
                    catch { await MainActor.run { self.showMessage("歌词已应用，但保存失败：\(error.localizedDescription)") } }
                }
            }
            lyricSearch = search
        }
        lyricSearch?.present(for:track)
    }
    func control(_ command: MusicCommand) {
        guard !demo, track != nil, !commandPending, !seekPending else { return }
        commandPending = true; lastCommand = command.rawValue + ": pending"; commandCount += 1; render()
        bridge.command(command) { [weak self] result in
            guard let self else { return }
            self.commandPending = false
            switch result {
            case .success: self.lastCommand = command.rawValue + ": ok"
            case .failure(let error): self.connectionError = error; self.lastCommand = command.rawValue + ": error"
            }
            self.nextPoll = 0; self.poll(); self.render()
        }
    }
    func resetPosition(save: Bool = true) {
        guard let screen = NSScreen.main else { return }
        panel.setFrameOrigin(NSPoint(x:screen.visibleFrame.midX-panel.frame.width/2,y:screen.visibleFrame.minY+68))
        if save { defaults.set(NSStringFromPoint(panel.frame.origin),forKey:"windowOrigin") }
    }
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ action: Selector, _ key: String = "", checked: Bool = false, in targetMenu: NSMenu) {
            let value = NSMenuItem(title: title, action: action, keyEquivalent: key)
            value.target = self
            value.state = checked ? .on : .off
            targetMenu.addItem(value)
        }
        item("显示悬浮歌词", #selector(toggleVisible), "h", checked: windows.floatingEnabled, in: menu)
        item("显示刘海歌词", #selector(toggleDock), checked: windows.islandEnabled, in: menu)
        item(locked ? "解锁悬浮歌词" : "锁定悬浮歌词", #selector(toggleLock), "l", in: menu)
        menu.addItem(.separator())
        item("退出浮光歌词", #selector(quit), "q", in: menu)
        return menu
    }
    @objc func openMenu() {
        status.menu = makeMenu(); status.button?.performClick(nil); status.menu = nil
    }
    @objc func toggleVisible() { windows.setFloatingEnabled(!windows.floatingEnabled) }
    @objc func toggleLock() {
        locked.toggle()
        if locked { floatingSettings?.close() }
        defaults.set(locked, forKey: "locked")
        windows.setFloatingLocked(locked)
    }
    @objc func resetWindow() { windows.reset() }
    @objc func toggleDock() { windows.setIslandEnabled(!windows.islandEnabled) }
    @objc func expandIsland() { windows.showExpanded() }
    @objc func earlier() { offset = min(30,offset + 0.5) }
    @objc func later() { offset = max(-30,offset - 0.5) }
    @objc func resetOffset() { offset = 0 }
    @objc func refreshLyrics() { if !demo { loadLyrics(refresh:true) } }
    @objc func reconnect() { demo = false; connectionError = nil; nextPoll = 0; clearTrack(); poll() }
    @objc func openMusic() { NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Music.app")) }
    @objc func openMusicLyrics() {
        guard !demo, !lyricsNavigator.busy else { return }
        navigationStatus = "opening"
        lyricsNavigator.open { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.lyrics): self.navigationStatus = "opened"
            case .success(.music): self.navigationStatus = "musicOpened: accessibilityNotEffective"
            case .failure(let error): self.navigationStatus = "error: \(error.localizedDescription)"; self.showMessage(error.localizedDescription)
            }
        }
    }
    @objc func showMusicLyricsPermission() {
        let alert = NSAlert()
        alert.messageText = MusicLyricsNavigator.trusted ? "Music 歌词界面权限已生效" : "当前版本的控制权限尚未生效"
        alert.informativeText = "点击歌名始终可以进入 Music；自动进入「播放中」歌词界面还需要控制权限。\n\n请在系统设置 → 隐私与安全 → 设备控制和数据访问（部分系统称为「辅助功能」）中检查浮光歌词。若开关已开启但仍未生效，请移除旧条目，再添加下方当前运行的应用。临时签名版本更新后可能需要重新授权。\n\n当前应用：\(Bundle.main.bundlePath)"
        alert.addButton(withTitle:"打开权限设置"); alert.addButton(withTitle:"关闭")
        NSApp.activate(ignoringOtherApps:true)
        if alert.runModal() == .alertFirstButtonReturn { MusicLyricsNavigator.openPermissionSettings() }
    }
    @objc func openPermissions() { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
    @objc func openDiagnostics() { NSWorkspace.shared.open(Self.support.appendingPathComponent("status.json")) }
    @objc func quit() { musicFollow.markExit(); NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification:Notification) {
        guard started else { return }
        musicFollow.markExit(); fetchTask?.cancel(); pollTimer?.invalidate(); renderTimer?.invalidate()
        defaults.synchronize()
    }
    @objc func importLRC() {
        guard let track, !demo else { showMessage("请先在 Apple Music 选择一首歌曲。"); return }
        let picker = NSOpenPanel(); picker.allowedContentTypes = [UTType(filenameExtension:"lrc") ?? .plainText,.plainText]
        picker.allowsMultipleSelection = false; picker.message = "为「\(track.title)」导入 UTF-8 时间轴歌词"
        NSApp.activate(ignoringOtherApps:true)
        picker.begin { [weak self] response in
            guard let self, response == .OK, let url = picker.url, self.track?.key == track.key else { return }
            do {
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) < 2_000_000 else { throw LyricsError.unavailable("LRC 文件过大。") }
                let document = LyricDocument.parse(try String(contentsOf:url,encoding:.utf8))
                guard !document.lines.isEmpty else { throw LyricsError.unavailable("没有识别到时间轴，请使用含 [00:12.34] 时间标签的 UTF-8 LRC。") }
                self.fetchTask?.cancel(); self.generation = UUID()
                self.document = document; self.source = "本地 LRC"; self.message = ""
                let value = LyricsResult(document:document,source:"本地 LRC")
                Task { try? await self.lyrics.save(value,for:track) }
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    func showMessage(_ text:String) { let alert = NSAlert(); alert.messageText = "浮光歌词"; alert.informativeText = text; NSApp.activate(ignoringOtherApps:true); alert.runModal() }
    @objc func toggleDemo() {
        if demo { reconnect(); return }
        clearTrack(); demo = true; connectionError = nil
        demoStarted = ProcessInfo.processInfo.systemUptime
        track = .init(id:"demo",title:"界面演示",artist:"浮光歌词",album:"",duration:20)
        sample = .init(position:0,playing:true,capturedAt:ProcessInfo.processInfo.systemUptime,duration:60)
        document = .parse("[00:00]让歌词，跟随你的音乐\n[00:05]保持专注，也不错过这一句\n[00:10]拖动到喜欢的位置\n[00:15]从菜单栏返回 Apple Music")
        source = "演示内容 · 非真实歌曲同步"
    }
}
