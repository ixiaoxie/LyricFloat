import Foundation
import Testing
@testable import LyricFloat

struct SupplementaryLyricsTests {
    private let track = MusicTrack(id: "local-id", title: "进入下一层新的梦之前", artist: "椅子乐团",
                                   album: "Shangri-La Is Calling", duration: 165)
    private let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func service(_ scenario: String) -> LyricsService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommunityFixture.self]
        config.httpAdditionalHeaders = ["X-Scenario": scenario]
        return LyricsService(cache: cache, session: URLSession(configuration: config))
    }

    @Test func usesKuwoAfterFailureOfPrimarySourcesAndCachesIt() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let result = try await service("kuwo").load(for: track)
        #expect(result.source == "酷我音乐 · 17")
        #expect(result.document.lines.map(\.time) == [20.125, 63, 109.9])
        #expect(result.document.lineIndex(at: 63) == 1)
        #expect(result.document.lines[1].text == "第二段\n译文")
        let cached = try await service("offline").load(for: track)
        #expect(cached.document.lines == result.document.lines)
    }

    @Test func resolvesAMLLViaAppleIDAndRejectsWrongVersions() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let result = try await service("apple").load(for: track)
        #expect(result.source == "AMLL · am · 1632142521")
        #expect(result.document.lines.map(\.time) == [20.25, 63, 109.75])
        #expect(result.document.lines.map(\.text) == ["测试", "A & B", "结尾"])
    }

    @Test func triesNetEaseIDWhenNoAppleCatalogResult() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let result = try await service("netease").load(for: track)
        #expect(result.source == "AMLL · ncm · 73")
    }

    @Test func manualSearchOnlyListsVerifiedCommunityFilesAndAllowsPreview() async throws {
        let lyrics = service("manual")
        let list = try await lyrics.searchCandidates(for: track, query: "进入下一层新的梦之前")
        #expect(list.filter { $0.provider == "AMLL" }.map(\.id) == ["amll-am:1632142521"])
        let match = try #require(list.first { $0.provider == "酷我音乐" })
        let preview = try await lyrics.fetch(match)
        #expect(preview.document.lines.count == 3)
    }

    @Test func noFakeSynchronizationFromUntimedText() async throws {
        let list = try await service("untimed").searchCandidates(for: track, query: "")
        #expect(!list.contains { $0.provider == "AMLL" })
    }
}

private final class CommunityFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let scenario = request.value(forHTTPHeaderField: "X-Scenario") ?? ""
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let (status, text) = response(scenario, url, query)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func response(_ mode: String, _ url: URL, _ query: [URLQueryItem]) -> (Int, String) {
        if mode == "offline" { return (503, "") }
        switch (url.host, url.path) {
        case ("search.kuwo.cn", "/r.s"):
            guard ["kuwo", "manual"].contains(mode), query.contains(URLQueryItem(name: "all", value: "进入下一层新的梦之前")) else {
                return (200, #"{"abslist":[]}"#)
            }
            return (200, """
            {'abslist':[
              {'MUSICRID':'MUSIC_15','SONGNAME':'进入下一层新的梦之前 (Live)','ARTIST':'椅子乐团','DURATION':165},
              {'MUSICRID':'MUSIC_16','NAME':'进入下一层新的梦之前','ARTIST':'其他歌手','DURATION':165},
              {'MUSICRID':'MUSIC_17','SONGNAME':'進入下一層新的夢之前','ARTIST':'椅子樂團 The Chairs','DURATION':'166'},
              {'MUSICRID':'MUSIC_18','NAME':'进入下一层新的梦之前','ARTIST':'椅子乐团','DURATION':210}
            ]}
            """)
        case ("www.kuwo.cn", "/openapi/v1/www/lyric/getlyric"):
            return (200, """
            {"data":{"lrclist":[{"time":63,"lineLyric":"第二段"},{"time":"20.125","lineLyric":"开头"},
            {"time":"63.0","lineLyric":"译文"},{"time":"bad","lineLyric":"忽略"},{"time":"109.9","lineLyric":"第三段"}]}}
            """)
        case ("itunes.apple.com", "/search"):
            if mode == "netease" { return (200, #"{"results":[]}"#) }
            return (200, """
            {"results":[
            {"trackId":456,"trackName":"进入下一层新的梦之前 (Live)","artistName":"椅子乐团","trackTimeMillis":165000},
            {"trackId":1632142521,"trackName":"進入下一層新的夢之前","artistName":"The Chairs","trackTimeMillis":165400}]}
            """)
        case ("music.163.com", "/api/search/get/web") where mode == "netease":
            return (200, #"{"result":{"songs":[{"id":73,"name":"进入下一层新的梦之前","artists":[{"name":"椅子乐团TheChairs"}],"duration":165000}]}}"#)
        case ("music.163.com", "/api/song/lyric") where mode == "netease":
            return (200, #"{"lrc":{"lyric":"无时间轴"}}"#)
        case ("raw.githubusercontent.com", _):
            let file = mode == "netease" ? "ncm-lyrics/73.ttml" : "am-lyrics/1632142521.ttml"
            guard url.path == "/amll-dev/amll-ttml-db/refs/heads/main/" + file else { return (404, "") }
            if mode == "untimed" { return (200, "<tt><body><p>普通文本</p></body></tt>") }
            return (200, """
            <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
            <head><metadata><p begin="0s">忽略</p></metadata></head><body><div>
            <p begin="00:20.250"><span>测</span><span>试</span><span ttm:role="x-bg"><span>和声</span></span></p>
            <p><span begin="63000ms">A &amp; B</span><span ttm:role="x-translation">翻译</span></p>
            <p begin="00:01:49.75">结尾</p></div></body></tt>
            """)
        default: return (503, "")
        }
    }
}
