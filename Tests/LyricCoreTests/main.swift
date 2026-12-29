import Foundation
import CoreGraphics
import LyricCore

var failures = 0
var assertions = 0
func record(_ okay: Bool, _ message: String, line: UInt) {
    assertions += 1
    if !okay { failures += 1; print("FAIL line \(line): \(message)") }
}
func XCTAssertEqual<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) { record(actual == expected, "\(actual) != \(expected)", line: line) }
func XCTAssertTrue(_ actual: Bool, line: UInt = #line) { record(actual, "expected true", line: line) }
func XCTAssertNil<T>(_ actual: T?, line: UInt = #line) { record(actual == nil, "expected nil", line: line) }
func XCTAssertNotNil<T>(_ actual: T?, line: UInt = #line) { record(actual != nil, "expected value", line: line) }

final class LyricCoreTests {
    func testTimestampPrecisionRepeatedTagsAndOffset() {
        let doc = LyricDocument.parse("[ar:Someone]\n[offset:250]\n[00:01.20][00:04.005]first\n[00:02]second")
        XCTAssertEqual(doc.lines.map(\.time), [0.95, 1.75, 3.755])
        XCTAssertEqual(doc.lines.map(\.text), ["first", "second", "first"])
    }
    func testBilingualAndBlankInstrumentalLine() {
        let doc = LyricDocument.parse("[00:01.00]hello\n[00:01.00]你好\n[00:03.00]\n[00:05.00]next")
        XCTAssertEqual(doc.lines.map(\.text), ["hello\n你好", "", "next"])
        XCTAssertNil(doc.lineIndex(at: 0.99))
        XCTAssertEqual(doc.lineIndex(at: 1), 0)
        XCTAssertEqual(doc.lineIndex(at: 4.9), 1)
        XCTAssertEqual(doc.lineIndex(at: 90), 2)
        XCTAssertNil(doc.lineIndex(at: .nan))
    }
    func testMalformedAndEnhancedWordTags() {
        let doc = LyricDocument.parse("[00:99.1]bad\n[foo]bad\n[00:01.50]<00:01.50>hello <00:02.00>world")
        XCTAssertEqual(doc.lines.map(\.text), ["hello world"])
        XCTAssertTrue(LyricDocument.parse("plain lyrics").lines.isEmpty)
    }
    func testPlayingInterpolatesButFreezesWhenStaleOrPaused() {
        let playing = PlaybackSample(position: 10, playing: true, capturedAt: 100, duration: 200)
        XCTAssertEqual(playing.projected(at: 100.5), 10.5)
        XCTAssertEqual(playing.projected(at: 105), 11.5)
        let paused = PlaybackSample(position: 10, playing: false, capturedAt: 100, duration: 200)
        XCTAssertEqual(paused.projected(at: 105), 10)
        XCTAssertEqual(playing.projected(at: 99), 10)
    }
    func testLineProgressUsesNextTimestampOrTrackEnd() {
        let doc = LyricDocument.parse("[00:02]first\n[00:06]\n[00:08]last")
        XCTAssertNil(doc.lineProgress(at: 1, index: nil, duration: 12))
        XCTAssertEqual(doc.lineProgress(at: 2, index: 0, duration: 12), 0)
        XCTAssertEqual(doc.lineProgress(at: 4, index: 0, duration: 12), 0.5)
        XCTAssertNil(doc.lineProgress(at: 7, index: 1, duration: 12))
        XCTAssertEqual(doc.lineProgress(at: 10, index: 2, duration: 12), 0.5)
        XCTAssertEqual(doc.lineProgress(at: 14, index: 2, duration: 12), 1)
        XCTAssertNil(doc.lineProgress(at: 8, index: 2, duration: 8))
    }
    func testSeekReanchorsAndDurationClamps() {
        let seek = PlaybackSample(position: 2, playing: true, capturedAt: 110, duration: 3)
        XCTAssertEqual(seek.projected(at: 110.25), 2.25)
        XCTAssertEqual(seek.projected(at: 112), 3)
    }
    func testMatchingRejectsWrongArtistsVersionsAndDuration() {
        XCTAssertNotNil(TrackMatcher.score(title:"Yellow", artist:"Coldplay", duration:267, candidateTitle:"YELLOW", candidateArtist:"Coldplay", candidateDuration:266.7))
        XCTAssertNil(TrackMatcher.score(title:"Yellow", artist:"Coldplay", duration:267, candidateTitle:"Yellow", candidateArtist:"Cover Band", candidateDuration:267))
        XCTAssertNil(TrackMatcher.score(title:"Yellow", artist:"Coldplay", duration:267, candidateTitle:"Yellow (Live)", candidateArtist:"Coldplay", candidateDuration:267))
        XCTAssertNil(TrackMatcher.score(title:"Yellow", artist:"Coldplay", duration:267, candidateTitle:"Yellow", candidateArtist:"Coldplay", candidateDuration:300))
    }
    func testRemasterAndChineseMetadataMatching() {
        XCTAssertNotNil(TrackMatcher.score(title:"Le Freak (2018 Remaster)",artist:"Chic",duration:328.56,candidateTitle:"Le Freak",candidateArtist:"Chic",candidateDuration:327.57))
        XCTAssertNotNil(TrackMatcher.score(title:"紅豆",artist:"王菲",duration:255,candidateTitle:"红豆",candidateArtist:"王菲",candidateDuration:256))
        XCTAssertNil(TrackMatcher.score(title:"Song",artist:"Chic",duration:200,candidateTitle:"Song",candidateArtist:"Chicago",candidateDuration:200))
    }
}

let suite = LyricCoreTests()
suite.testTimestampPrecisionRepeatedTagsAndOffset()
suite.testBilingualAndBlankInstrumentalLine()
suite.testMalformedAndEnhancedWordTags()
suite.testPlayingInterpolatesButFreezesWhenStaleOrPaused()
suite.testLineProgressUsesNextTimestampOrTrackEnd()
suite.testSeekReanchorsAndDurationClamps()
suite.testMatchingRejectsWrongArtistsVersionsAndDuration()
suite.testRemasterAndChineseMetadataMatching()
let floating = CGRect(x: 300, y: 200, width: 760, height: 164)
let normalPanel = WindowGeometry.floatingPanelSize(fontSize: 28)
let largePanel = WindowGeometry.floatingPanelSize(fontSize: 38)
XCTAssertTrue(normalPanel.width < floating.width && normalPanel.height < floating.height)
XCTAssertTrue(largePanel.width > normalPanel.width && largePanel.height > normalPanel.height)
XCTAssertTrue(WindowGeometry.floatingPanelSize(fontSize: 12).width >= 160)
let narrowed = WindowGeometry.resized(floating, edges: [.left, .bottom], dx: 900, dy: 900)
XCTAssertEqual(narrowed.size, WindowGeometry.minimumSize)
XCTAssertEqual(narrowed.maxX, floating.maxX)
XCTAssertEqual(narrowed.maxY, floating.maxY)
XCTAssertEqual(WindowGeometry.resized(floating, edges: .right, dx: 110, dy: 500).size, CGSize(width: 870, height: 164))
let external = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
let compact = WindowGeometry.dockedFrame(screen: external, topInset: 0, notchWidth: 0, expanded: false)
let expanded = WindowGeometry.dockedFrame(screen: external, topInset: 0, notchWidth: 0, expanded: true)
XCTAssertEqual(compact.maxY, external.maxY)
XCTAssertTrue(abs(expanded.midX - compact.midX) < 0.001)
XCTAssertEqual(expanded.maxY, compact.maxY)
XCTAssertTrue(WindowGeometry.shouldDock(CGRect(x: -1160, y: 850, width: 400, height: 200), screen: external, topInset: 0, notchWidth: 0))
XCTAssertTrue(!WindowGeometry.shouldDock(CGRect(x: -1910, y: 850, width: 400, height: 200), screen: external, topInset: 0, notchWidth: 0))
let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)
let cap = WindowGeometry.dockedFrame(screen: notched, topInset: 38, notchWidth: 180, expanded: false)
XCTAssertEqual(cap.height, 68)
XCTAssertEqual(cap.maxY, 982)
XCTAssertEqual(WindowGeometry.visibleFrame(CGRect(x: -3000, y: 1500, width: 800, height: 200), in: external), CGRect(x: -1920, y: 880, width: 800, height: 200))
XCTAssertTrue(PlaybackSeek.permitsCommit(scrubbing:true,startedTrack:"A",currentTrack:"A"))
XCTAssertTrue(!PlaybackSeek.permitsCommit(scrubbing:true,startedTrack:"A",currentTrack:"B"))
XCTAssertTrue(!PlaybackSeek.permitsCommit(scrubbing:true,startedTrack:nil,currentTrack:"B"))
XCTAssertTrue(!PlaybackSeek.permitsCommit(scrubbing:true,startedTrack:"A",currentTrack:nil))
XCTAssertTrue(PlaybackSeek.permitsCommit(scrubbing:false,startedTrack:nil,currentTrack:"B"))
XCTAssertEqual(PlaybackSeek.target(-10,duration:200),0)
XCTAssertEqual(PlaybackSeek.target(300,duration:200),199.95)
XCTAssertNil(PlaybackSeek.target(.nan,duration:200))
XCTAssertNil(PlaybackSeek.target(20,duration:.infinity))
XCTAssertNil(PlaybackSeek.target(20,duration:0))
XCTAssertEqual(compact.height,58)
XCTAssertEqual(cap.width,notched.width * 0.16)
let fullscreenCap = WindowGeometry.dockedFrame(screen:notched,topInset:38,notchWidth:180,expanded:false,hideLyrics:true)
XCTAssertEqual(fullscreenCap.height,38)
XCTAssertEqual(fullscreenCap.maxY,cap.maxY)
XCTAssertEqual(fullscreenCap.width,cap.width)
XCTAssertTrue(WindowGeometry.coversFullScreen(notched,screen:notched,topInset:38))
// A maximized window below the notch is not proof of a full-screen Space.
XCTAssertTrue(!WindowGeometry.coversFullScreen(CGRect(x:0,y:0,width:1512,height:944),screen:notched,topInset:38))
XCTAssertTrue(!WindowGeometry.coversFullScreen(CGRect(x:0,y:70,width:1512,height:874),screen:notched,topInset:38))
XCTAssertTrue(!WindowGeometry.coversFullScreen(CGRect(x:756,y:0,width:756,height:944),screen:notched,topInset:38))
let dialog = CGRect(x:500,y:350,width:500,height:280)
// A background window belonging to the same app must not hide the current Space's lyrics.
XCTAssertTrue(!WindowGeometry.hasFullScreenWindow([(owner:7,frame:dialog),(owner:7,frame:notched)],screen:notched,topInset:38))
XCTAssertTrue(!WindowGeometry.hasFullScreenWindow([(owner:7,frame:dialog),(owner:8,frame:notched)],screen:notched,topInset:38))
XCTAssertTrue(!WindowGeometry.hasFullScreenWindow([(owner:7,frame:CGRect(x:0,y:80,width:1512,height:864))],screen:notched,topInset:38))
XCTAssertTrue(WindowGeometry.hasFullScreenWindow([(owner:7,frame:notched)],screen:notched,topInset:38))
XCTAssertTrue(!WindowGeometry.hasFullScreenWindow([(owner:7,frame:external)],screen:notched,topInset:38))
let red = ArtworkColor.dominant(Array(repeating:RGB(0.9,0.1,0.1),count:70)+Array(repeating:RGB(0.1,0.1,0.9),count:30))
XCTAssertTrue(red.r > red.b)
XCTAssertTrue(ArtworkColor.luminance(red) >= 0.38)
XCTAssertEqual(ArtworkColor.dominant([]),.white)
XCTAssertEqual(ArtworkColor.dominant([RGB(0,0,0),RGB(0.5,0.5,0.5),.white]),.white)
let blue = ArtworkColor.dominant(Array(repeating:RGB(0.02,0.03,0.3),count:100))
XCTAssertTrue(blue.b > blue.r)
XCTAssertTrue(ArtworkColor.luminance(blue) >= 0.38)
XCTAssertEqual(LyricMarquee.offset(elapsed:5,textWidth:100,viewportWidth:200),0)
XCTAssertEqual(LyricMarquee.offset(elapsed:0.5,textWidth:400,viewportWidth:200),0)
XCTAssertEqual(LyricMarquee.offset(elapsed:3,textWidth:400,viewportWidth:200),48)
XCTAssertEqual(LyricMarquee.offset(elapsed:9.5,textWidth:400,viewportWidth:200),200)
XCTAssertEqual(LyricMarquee.offset(elapsed:11,textWidth:400,viewportWidth:200),0)
XCTAssertEqual(LyricMarquee.offset(elapsed:-1,textWidth:400,viewportWidth:200),0)
// Discovery must remove promotional movie labels without discarding recording versions.
let mergedTiming = LyricDocument.parse("[00:54.45]第一句完整测试歌词 第二句完整测试歌词\n[01:14.63]下一段")
let splitTiming = LyricDocument.parse("[00:54.46]第一句完整测试歌词\n[00:57.29]第二句完整测试歌词\n[01:14.67]下一段")
let differentTiming = LyricDocument.parse("[00:54.46]第一句完整测试歌词\n[00:57.29]其他文字\n[01:14.67]下一段")
XCTAssertTrue(splitTiming.splitsMergedLines(in: mergedTiming))
XCTAssertEqual(differentTiming.splitsMergedLines(in: mergedTiming), false)
XCTAssertEqual(splitTiming.lineProgress(at: 65, index: 1, duration: 192), 1)
XCTAssertTrue(splitTiming.isInferredInstrumental(at: 65, index: 1, duration: 192))
XCTAssertEqual(splitTiming.isInferredInstrumental(at: 58, index: 1, duration: 192), false)
let markedBreak = LyricDocument.parse("[00:54.46]第一句完整测试歌词\n[01:04.50]\n[01:14.67]下一段")
XCTAssertEqual(markedBreak.isInferredInstrumental(at: 63, index: 0, duration: 192), false)
XCTAssertEqual(LyricSearch.titleForSearch("小幸运 (电影《我的少女时代》主题曲)"), "小幸运")
XCTAssertEqual(LyricSearch.titleForSearch("小幸运 - 电影《我的少女时代》主题曲"), "小幸运")
XCTAssertEqual(LyricSearch.titleForSearch("Skyfall (From \"Skyfall\")"), "Skyfall")
XCTAssertEqual(LyricSearch.titleForSearch("Song (Live)"), "Song (Live)")
XCTAssertEqual(LyricSearch.titleForSearch("Song (Acoustic Version)"), "Song (Acoustic Version)")
XCTAssertEqual(LyricSearch.titleForSearch("Song (电影主题曲 Live)"), "Song (电影主题曲 Live)")
XCTAssertEqual(LyricSearch.queries(title:"小幸运 (电影《我的少女时代》主题曲)", artist:"田馥甄"), ["小幸运 (电影《我的少女时代》主题曲) 田馥甄", "小幸运 田馥甄", "小幸运"])
XCTAssertEqual(LyricSearch.queries(title:"Yellow", artist:"Coldplay"), ["Yellow Coldplay", "Yellow"])
XCTAssertEqual(LyricSearch.queries(title:"", artist:""), [])
XCTAssertNotNil(LyricSearch.score(title:"小幸运 (电影《我的少女时代》主题曲)",artist:"田馥甄",duration:265,candidateTitle:"小幸运",candidateArtist:"田馥甄",candidateDuration:264))
XCTAssertNotNil(LyricSearch.score(title:"紅豆",artist:"王菲",duration:255,candidateTitle:"红豆",candidateArtist:"王菲",candidateDuration:256))
let timedTTML = TTMLLyrics.parse(Data("""
<tt><body><div><p begin="1:01.02">第二行</p><p><span begin="500ms">第</span><span begin="1s">一行</span></p>
<p begin="00:99.99">无效时间</p><p>缺少时间</p></div></body></tt>
""".utf8))
XCTAssertEqual(timedTTML?.lines.map(\.time), [0.5, 61.02])
XCTAssertEqual(timedTTML?.lines.map(\.text), ["第一行", "第二行"])
XCTAssertNil(TTMLLyrics.parse(Data("<tt><body><p>无时间轴</p></body></tt>".utf8)))
XCTAssertNil(TTMLLyrics.parse(Data("<tt><body><p begin='1s'>截断</p>".utf8)))
XCTAssertNil(TTMLLyrics.parse(Data("<!DOCTYPE tt><tt><body><p begin='1s'>忽略</p></body></tt>".utf8)))
for credit in ["椅子樂團 The Chairs", "The Chairs", "The Chairs 椅子乐团", "椅子樂團TheChairs"] {
    XCTAssertNotNil(LyricSearch.score(title:"进入下一层新的梦之前",artist:"椅子乐团",duration:165,
                                      candidateTitle:"進入下一層新的夢之前",candidateArtist:credit,candidateDuration:165.6))
}
for credit in ["椅子乐团 Cover", "The Chairs Tribute", "其他乐团"] {
    XCTAssertNil(LyricSearch.score(title:"进入下一层新的梦之前",artist:"椅子乐团",duration:165,
                                   candidateTitle:"進入下一層新的夢之前",candidateArtist:credit,candidateDuration:165.6))
}
XCTAssertEqual(LyricSearch.queries(title:"说爱你", artist:"JOLIN 蔡依林"),
               ["说爱你 JOLIN 蔡依林", "说爱你 蔡依林", "说爱你"])
XCTAssertNotNil(LyricSearch.score(title:"说爱你",artist:"JOLIN 蔡依林",duration:226,
                                 candidateTitle:"說愛你",candidateArtist:"蔡依林",candidateDuration:225.9))
XCTAssertNil(LyricSearch.score(title:"说爱你",artist:"JOLIN 蔡依林",duration:226,
                              candidateTitle:"說愛你 (Live)",candidateArtist:"蔡依林",candidateDuration:225.9))
XCTAssertNil(LyricSearch.score(title:"说爱你",artist:"JOLIN 蔡依林",duration:226,
                              candidateTitle:"說愛你",candidateArtist:"DJ 蔡依林",candidateDuration:225.9))
XCTAssertEqual(LyricSearch.queries(title:"不想去遠方 (Do Not Want to Go the Distance)", artist:"盧廣仲 (Crowd Lu)"),
               ["不想去遠方 (Do Not Want to Go the Distance) 盧廣仲 (Crowd Lu)", "不想去遠方 盧廣仲", "不想去遠方"])
XCTAssertNotNil(LyricSearch.score(title:"不想去遠方 (Do Not Want to Go the Distance)",artist:"盧廣仲 (Crowd Lu)",duration:251,
                                 candidateTitle:"不想去远方",candidateArtist:"卢广仲",candidateDuration:251.706))
XCTAssertNil(LyricSearch.score(title:"不想去遠方 (Live)",artist:"盧廣仲",duration:251,
                              candidateTitle:"不想去远方",candidateArtist:"卢广仲",candidateDuration:251))
XCTAssertNil(LyricSearch.score(title:"不想去遠方 (Do Not Want to Go the Distance)",artist:"盧廣仲 (Crowd Lu)",duration:251,
                              candidateTitle:"不想去远方",candidateArtist:"小白",candidateDuration:251))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:200,candidateTitle:"Another Song",candidateArtist:"Artist",candidateDuration:200))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:200,candidateTitle:"Song (Live)",candidateArtist:"Artist",candidateDuration:200))
XCTAssertNil(LyricSearch.score(title:"Song (Club Remix)",artist:"Artist",duration:200,candidateTitle:"Song (Radio Remix)",candidateArtist:"Artist",candidateDuration:200))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:200,candidateTitle:"Song",candidateArtist:"Different Artist",candidateDuration:200))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:200,candidateTitle:"Song",candidateArtist:"Artist",candidateDuration:212))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:0,candidateTitle:"Song",candidateArtist:"Artist",candidateDuration:200))
XCTAssertNil(LyricSearch.score(title:"Song",artist:"Artist",duration:.nan,candidateTitle:"Song",candidateArtist:"Artist",candidateDuration:200))
// A Music process lifetime, not a playback state, defines a follow cycle.
XCTAssertEqual(MusicFollowPolicy.action(enabled:false,session:"A",handled:nil,mainRunning:false), .none)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:nil,handled:nil,mainRunning:false), .none)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"A",handled:nil,mainRunning:false), .launch)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"A",handled:nil,mainRunning:true), .record)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"A",handled:"A",mainRunning:false), .none)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"B",handled:"A",mainRunning:false), .launch)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"B",handled:"A",mainRunning:true), .record)
XCTAssertEqual(MusicFollowPolicy.shouldExit(enabled:true,terminatedBundle:"com.apple.Music",musicStillRunning:false), true)
XCTAssertEqual(MusicFollowPolicy.shouldExit(enabled:false,terminatedBundle:"com.apple.Music",musicStillRunning:false), false)
XCTAssertEqual(MusicFollowPolicy.shouldExit(enabled:true,terminatedBundle:"other",musicStillRunning:false), false)
XCTAssertEqual(MusicFollowPolicy.shouldExit(enabled:true,terminatedBundle:"com.apple.Music",musicStillRunning:true), false)
// Repeated navigation must ensure state, never blindly toggle it.
XCTAssertEqual(MusicLyricsStep.next(fullScreen:true,playerVisible:true,lyricsOn:true), .leaveFullScreen)
XCTAssertEqual(MusicLyricsStep.next(fullScreen:false,playerVisible:false,lyricsOn:nil), .openPlayer)
XCTAssertEqual(MusicLyricsStep.next(fullScreen:false,playerVisible:true,lyricsOn:false), .showLyrics)
XCTAssertEqual(MusicLyricsStep.next(fullScreen:false,playerVisible:true,lyricsOn:true), .done)
XCTAssertEqual(MusicLyricsStep.next(fullScreen:false,playerVisible:true,lyricsOn:nil), .unavailable)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"B",handled:"A",mainRunning:true,mainExiting:true), .none)
XCTAssertEqual(MusicFollowPolicy.action(enabled:true,session:"B",handled:"A",mainRunning:false,mainExiting:true), .launch)
XCTAssertEqual(MusicLyricsStep.next(fullScreen:false,playerVisible:true,lyricsOn:true,minimized:true), .restoreWindow)
for width:CGFloat in [1024,1280,1440,1470,1512,1728,1920,2560,3840] {
    let screen = CGRect(x: -width,y:0,width:width,height:1080)
    XCTAssertEqual(WindowGeometry.dockedFrame(screen:screen,topInset:0,notchWidth:0,expanded:false).width, width * 0.16)
    XCTAssertEqual(WindowGeometry.dockedFrame(screen:screen,topInset:0,notchWidth:0,expanded:true).width, max(560, width * 0.42))
}
let narrowBuiltIn = CGRect(x: 0, y: 0, width: 1024, height: 665)
let narrowExpanded = WindowGeometry.dockedFrame(screen: narrowBuiltIn, topInset: 38, notchWidth: 180, expanded: true)
XCTAssertEqual(narrowExpanded, CGRect(x: 232, y: 443, width: 560, height: 222))
let narrowCompact = WindowGeometry.dockedFrame(screen: narrowBuiltIn, topInset: 38, notchWidth: 180, expanded: false)
XCTAssertEqual(narrowCompact.width, 236)
XCTAssertEqual(narrowCompact.maxY, narrowBuiltIn.maxY)
let displays = [CGRect(x:0,y:0,width:1512,height:982), CGRect(x:-2560,y:0,width:2560,height:1440)]
XCTAssertEqual(WindowGeometry.dropScreenIndex(at:CGPoint(x:-1200,y:700),screens:displays),1)
XCTAssertEqual(WindowGeometry.dropScreenIndex(at:CGPoint(x:800,y:500),screens:displays),0)
XCTAssertEqual(WindowGeometry.dropScreenIndex(at:CGPoint(x:-1200,y:1600),screens:displays),1)
XCTAssertNil(WindowGeometry.dropScreenIndex(at:.zero,screens:[]))
XCTAssertTrue(WindowGeometry.hideCompactLyrics(hasTrack:true,fullScreen:true,hideInFullScreen:true))
XCTAssertTrue(!WindowGeometry.hideCompactLyrics(hasTrack:true,fullScreen:true,hideInFullScreen:false))
XCTAssertTrue(WindowGeometry.hideCompactLyrics(hasTrack:false,fullScreen:false,hideInFullScreen:false))
// A timed-out mutation can still complete. Confirm its result without writing again.
enum FavoriteTestError: Error { case timeout, changedTrack }
var favoriteWrites = 0, favoriteReads = 0
let lateFavorite = try? FavoriteConfirmation.perform(action: {
    favoriteWrites += 1
    throw FavoriteTestError.timeout
}, confirmed: {
    favoriteReads += 1
    return favoriteReads == 3
}, wait: {})
XCTAssertEqual(lateFavorite,true)
XCTAssertEqual(favoriteWrites,1)
XCTAssertEqual(favoriteReads,3)
var keptTimeout = false
do {
    _ = try FavoriteConfirmation.perform(action:{ throw FavoriteTestError.timeout },confirmed:{false},attempts:2,wait:{})
} catch FavoriteTestError.timeout { keptTimeout = true } catch {}
XCTAssertTrue(keptTimeout)
var stoppedForTrackChange = false
do {
    _ = try FavoriteConfirmation.perform(action:{ throw FavoriteTestError.timeout },confirmed:{ throw FavoriteTestError.changedTrack },wait:{})
} catch FavoriteTestError.changedTrack { stoppedForTrackChange = true } catch {}
XCTAssertTrue(stoppedForTrackChange)
// Music can report the new track before its artwork changes.
let oldCover = Data([1])
let newCover = Data([2])
var artworkHistory = AlbumArtworkHistory()
XCTAssertTrue(artworkHistory.accept(oldCover, forTrack: "A", album: "跨时代"))
XCTAssertTrue(!artworkHistory.accept(oldCover, forTrack: "B", album: nil))
XCTAssertTrue(!artworkHistory.accept(oldCover, forTrack: "B", album: "思念病"))
XCTAssertTrue(artworkHistory.accept(newCover, forTrack: "B", album: "思念病"))
XCTAssertTrue(!artworkHistory.accept(oldCover, forTrack: "C", album: "其他专辑"))
XCTAssertTrue(!artworkHistory.accept(newCover, forTrack: "A", album: "跨时代"))
XCTAssertTrue(artworkHistory.accept(oldCover, forTrack: "A", album: "跨时代"))
XCTAssertTrue(artworkHistory.accept(oldCover, forTrack: "A2", album: "跨时代"))

var catalogHistory = AlbumArtworkHistory()
catalogHistory.record(Data(repeating: 100, count: 4096), forTrack: "first", album: "A")
let recompressed = Data(repeating: 103, count: 4096)
XCTAssertTrue(!catalogHistory.accept(recompressed, forTrack: "second", album: "B"))
XCTAssertTrue(catalogHistory.accept(recompressed, forTrack: "third", album: "A"))
XCTAssertTrue(catalogHistory.accept(Data(repeating: 140, count: 4096), forTrack: "second", album: "B"))

var artworkCorrection = AlbumArtworkHistory()
XCTAssertTrue(artworkCorrection.accept(oldCover, forTrack: "B", album: "思念病"))
XCTAssertTrue(artworkCorrection.accept(newCover, forTrack: "B", album: "思念病"))
XCTAssertTrue(artworkCorrection.accept(oldCover, forTrack: "A", album: "跨时代"))
print("\(assertions) assertions, \(failures) failures")
exit(failures == 0 ? 0 : 1)
