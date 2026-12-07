import Foundation
import Testing
@testable import LyricFloat

struct KugouTests {
    private let track = MusicTrack(id: "test", title: "说爱你", artist: "JOLIN 蔡依林", album: "看我72变", duration: 226)
    private let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func automaticFallbackRejectsLiveAndCoverThenCachesSynchronizedLyrics() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let service = makeService()
        let result = try await service.load(for: track)
        #expect(result.source == "酷狗音乐 · 3")
        #expect(result.document.lines.map(\.time) == [85, 125])
        #expect(result.document.lineIndex(at: 85) == 0)

        let cached = try await makeService(offline: true).load(for: track)
        #expect(cached.document.lines == result.document.lines)
        #expect(cached.source == result.source)
    }

    @Test func manualSearchCanPreviewAnotherRecordingWithoutUsingCurrentTrackDuration() async throws {
        let service = makeService()
        let candidates = try await service.searchCandidates(for: track, query: "蔡依林 - 说爱你 (Live)")
        let live = try #require(candidates.first { $0.provider == "酷狗音乐" })
        #expect(live.title == "說愛你 (Live)")
        #expect(live.duration == 190)
        let preview = try await service.fetch(live)
        #expect(preview.source == "酷狗音乐 · 1")
        #expect(preview.document.lines.count == 2)
    }

    private func makeService(offline: Bool = false) -> LyricsService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LyricsFixtureProtocol.self]
        if offline { configuration.httpAdditionalHeaders = ["X-Fixture-Offline": "1"] }
        return LyricsService(cache: cache, session: URLSession(configuration: configuration))
    }
}

private final class LyricsFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              request.value(forHTTPHeaderField: "X-Fixture-Offline") == nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let (status, body) = response(host: url.host ?? "", path: url.path, query: query)
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func response(host: String, path: String, query: [String: String]) -> (Int, String) {
        switch (host, path) {
        case ("lrclib.net", "/api/get"): return (404, "null")
        case ("lrclib.net", "/api/search"): return (200, "[]")
        case ("music.163.com", _): return (503, "null")
        case ("u.y.qq.com", _): return (200, #"{"code":0,"req":{"code":0,"data":{"body":{"song":{"list":[]}}}}}"#)
        case ("lyrics.kugou.com", "/search"):
            if query["keyword"] == "蔡依林 - 说爱你", query["duration"] == "226000" {
                return (200, """
                    {"status":200,"candidates":[
                      {"id":"1","accesskey":"ABC1","song":"說愛你 (Live)","singer":"蔡依林","duration":226000},
                      {"id":"2","accesskey":"ABC2","song":"說愛你","singer":"另一位歌手","duration":226000},
                      {"id":"3","accesskey":"ABC3","song":"說愛你","singer":"蔡依林","duration":225900}
                    ]}
                    """)
            }
            if query["keyword"] == "蔡依林 - 说爱你 (Live)", query["duration"] == "0" {
                return (200, #"{"status":200,"candidates":[{"id":"1","accesskey":"ABC1","song":"說愛你 (Live)","singer":"蔡依林","duration":190000}]}"#)
            }
            return (200, #"{"status":200,"candidates":[]}"#)
        case ("lyrics.kugou.com", "/download"):
            guard query["charset"] == "utf8", query["fmt"] == "lrc", let id = query["id"], query["accesskey"] == "ABC\(id)" else {
                return (400, "null")
            }
            let content = Data("\u{FEFF}[01:25.00]测试前段\r\n[02:05.00]测试后段".utf8).base64EncodedString()
            return (200, "{\"status\":200,\"content\":\"\(content)\"}")
        default: return (500, "null")
        }
    }
}
