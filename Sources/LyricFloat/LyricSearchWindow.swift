import AppKit
import LyricCore

final class LyricSearchWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let service:LyricsService
    private var track:MusicTrack?
    private var candidates:[LyricCandidate] = []
    private var allCandidates:[LyricCandidate] = []
    private let sourceFilter = NSPopUpButton()
    private var searchTask:Task<Void,Never>?
    private var previewTask:Task<Void,Never>?
    private var generation = UUID()
    private var selectionToken = UUID()
    private var selectedResult:LyricsResult?
    private let query = NSSearchField()
    private let table = NSTableView()
    private let status = NSTextField(labelWithString:"")
    private let preview = NSTextView()
    private let apply = NSButton(title:"使用所选歌词",target:nil,action:nil)
    var currentTrackKey:(() -> String?)?
    var onApply:((MusicTrack,LyricsResult) -> Void)?
    var onImport:(() -> Void)?

    init(service:LyricsService) {
        self.service = service
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:720,height:568),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        w.title = "搜索与选择歌词"; w.isReleasedWhenClosed = false
        super.init(window:w); w.delegate = self
        let content = NSView(frame:w.contentLayoutRect); w.contentView = content
        query.frame = NSRect(x:20,y:512,width:490,height:30); query.placeholderString = "曲名、歌手或版本"; query.target = self; query.action = #selector(search)
        query.sendsSearchStringImmediately = false; query.sendsWholeSearchString = true; query.setAccessibilityLabel("搜索歌词")
        content.addSubview(query)
        let go = NSButton(title:"搜索",target:self,action:#selector(search)); go.frame = NSRect(x:520,y:512,width:76,height:30); content.addSubview(go)
        let local = NSButton(title:"导入 LRC",target:self,action:#selector(importLocal)); local.frame = NSRect(x:603,y:512,width:98,height:30); content.addSubview(local)
        status.frame = NSRect(x:20,y:462,width:505,height:40); status.font = .systemFont(ofSize:12); status.textColor = .secondaryLabelColor; status.maximumNumberOfLines = 2; status.lineBreakMode = .byWordWrapping; content.addSubview(status)
        sourceFilter.frame = NSRect(x:536,y:467,width:165,height:28); sourceFilter.addItems(withTitles:["全部来源"] + LyricProvider.allCases.map(\.rawValue))
        sourceFilter.target = self; sourceFilter.action = #selector(filterSource); sourceFilter.setAccessibilityLabel("歌词来源筛选"); content.addSubview(sourceFilter)
        for (id,title,width) in [("song","歌曲 / 歌手 / 专辑",400.0),("source","歌词源",90.0),("time","时长",62.0),("sync","时间轴",100.0)] {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id)); column.title = title; column.width = width; table.addTableColumn(column)
        }
        table.rowHeight = 46; table.usesAlternatingRowBackgroundColors = true; table.allowsMultipleSelection = false
        table.delegate = self; table.dataSource = self; table.setAccessibilityLabel("歌词候选版本")
        let scroll = NSScrollView(frame:NSRect(x:20,y:194,width:680,height:258)); scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder; scroll.documentView = table; content.addSubview(scroll)
        let caption = NSTextField(labelWithString:"歌词预览（选择后载入）"); caption.frame = NSRect(x:20,y:164,width:400,height:20); caption.font = .systemFont(ofSize:12,weight:.medium); content.addSubview(caption)
        preview.frame = NSRect(x:0,y:0,width:660,height:101)
        preview.minSize = NSSize(width:0,height:101); preview.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        preview.isVerticallyResizable = true
        preview.isEditable = false; preview.isSelectable = true; preview.font = .systemFont(ofSize:13); preview.textContainerInset = NSSize(width:8,height:8); preview.autoresizingMask = [.width]; preview.isHorizontallyResizable = false; preview.textContainer?.widthTracksTextView = true
        let previewScroll = NSScrollView(frame:NSRect(x:20,y:57,width:680,height:101)); previewScroll.hasVerticalScroller = true; previewScroll.borderType = .bezelBorder; previewScroll.documentView = preview; content.addSubview(previewScroll)
        apply.frame = NSRect(x:555,y:14,width:148,height:30); apply.target = self; apply.action = #selector(useSelection); apply.isEnabled = false; content.addSubview(apply)
        let hint = NSTextField(labelWithString:"选择会记住到当前歌曲；不同版本请核对歌手和时长。"); hint.frame = NSRect(x:20,y:20,width:530,height:20); hint.font = .systemFont(ofSize:11); hint.textColor = .secondaryLabelColor; content.addSubview(hint)
        w.center()
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present(for track:MusicTrack) {
        self.track = track; query.stringValue = "\(track.title) \(track.artist)"
        showWindow(nil); NSApp.activate(ignoringOtherApps:true); window?.makeKeyAndOrderFront(nil)
        beginSearch(query:"")
    }
    @objc private func search() { beginSearch(query:query.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)) }
    private func beginSearch(query:String) {
        guard let track else { return }
        searchTask?.cancel(); previewTask?.cancel(); generation = UUID(); selectionToken = UUID()
        let expected = generation
        candidates = []; allCandidates = []; selectedResult = nil; apply.isEnabled = false; preview.string = ""; table.reloadData()
        status.stringValue = "正在搜索同步歌词…"
        searchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await service.searchCandidates(for:track,query:query)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.generation == expected else { return }
                    self.allCandidates = results; self.filterSource()
                    self.status.stringValue = results.isEmpty ? "没有找到候选。可缩短曲名、只输入歌手与主标题，或导入 LRC。" : "找到 \(results.count) 个候选；请选择版本预览。来源不代表 Apple Music 内置歌词。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { if self.generation == expected { self.status.stringValue = error.localizedDescription } }
            }
        }
    }
    @objc private func filterSource() {
        previewTask?.cancel(); selectionToken = UUID(); selectedResult = nil; apply.isEnabled = false; preview.string = ""
        let provider = sourceFilter.indexOfSelectedItem == 0 ? nil : sourceFilter.titleOfSelectedItem
        candidates = provider.map { name in allCandidates.filter { $0.provider == name } } ?? allCandidates
        table.deselectAll(nil); table.reloadData()
    }
    func numberOfRows(in tableView:NSTableView) -> Int { candidates.count }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        guard candidates.indices.contains(row),let id = tableColumn?.identifier.rawValue else { return nil }
        let c = candidates[row]
        let field = NSTextField(labelWithString:""); field.lineBreakMode = .byTruncatingTail; field.font = .systemFont(ofSize:12)
        switch id {
        case "song": field.stringValue = "\(c.title)\n\(c.artist) · \(c.album)"; field.maximumNumberOfLines = 2
        case "source": field.stringValue = c.provider
        case "time": field.stringValue = AppController.time(c.duration)
        default: field.stringValue = c.hasSyncedLyrics.map { $0 ? "同步歌词" : "无时间轴" } ?? "待检查"
        }
        field.toolTip = "\(c.title) · \(c.artist) · \(c.album) · \(c.provider)"
        return field
    }
    func tableViewSelectionDidChange(_ notification:Notification) {
        previewTask?.cancel(); selectionToken = UUID(); selectedResult = nil; apply.isEnabled = false
        let row = table.selectedRow
        guard candidates.indices.contains(row) else { preview.string = ""; return }
        let candidate = candidates[row], expected = selectionToken
        preview.string = "正在载入歌词…"
        previewTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await service.fetch(candidate)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.selectionToken == expected else { return }
                    self.selectedResult = result
                    self.preview.string = result.document.lines.prefix(10).map { "[\(AppController.time($0.time))] \($0.text)" }.joined(separator:"\n")
                    self.apply.isEnabled = self.currentTrackKey?() == self.track?.key
                    if !self.apply.isEnabled { self.status.stringValue = "播放歌曲已切换，请重新打开搜索窗口。" }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { if self.selectionToken == expected { self.preview.string = error.localizedDescription } }
            }
        }
    }
    @objc private func useSelection() {
        guard let track, let result = selectedResult else { return }
        guard currentTrackKey?() == track.key else { apply.isEnabled = false; status.stringValue = "播放歌曲已切换，请重新打开搜索窗口。"; return }
        onApply?(track,result); window?.close()
    }
    @objc private func importLocal() { onImport?() }
    func windowWillClose(_ notification:Notification) { searchTask?.cancel(); previewTask?.cancel(); generation = UUID(); selectionToken = UUID() }
}
