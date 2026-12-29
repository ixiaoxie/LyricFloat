import Foundation
import CryptoKit
import LyricCore

struct LyricsResult: Codable {
    var document: LyricDocument
    var source: String
    var checkedLineBreaks: Bool? = nil
}

struct LyricCandidate: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var provider: String
    var hasSyncedLyrics: Bool?
    var kugouAccessKey: String? = nil
}

enum LyricProvider: String, CaseIterable {
    case netease = "网易云"
    case lrclib = "LRCLIB"
    case qqMusic = "QQ 音乐"
    case kugou = "酷狗音乐"
    case kuwo = "酷我音乐"
    case amll = "AMLL"

    static let primary: [Self] = [.netease, .lrclib, .qqMusic, .kugou]
    static let supplementary: [Self] = [.kuwo, .amll]
}

enum LyricsError: LocalizedError {
    case unavailable(String)
    case temporarilyUnavailable
    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .temporarilyUnavailable: return "歌词来源暂时不可用，稍后会自动重试。"
        }
    }
}

actor LyricsService {
    private let cache: URL
    private let session: URLSession
    private var blockedUntil: [String: Date] = [:]
    private var discoveredLyrics: [String: LyricsResult] = [:]

    init(cache: URL? = nil, session: URLSession? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.cache = cache ?? base.appendingPathComponent("LyricFloat/Lyrics", isDirectory: true)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 10
        self.session = session ?? URLSession(configuration: config)
    }
    func file(for track: MusicTrack) -> URL {
        let key = SHA256.hash(data: Data(track.key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cache.appendingPathComponent(key + ".json")
    }
    func save(_ value: LyricsResult, for track: MusicTrack) throws {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var stored = value
        stored.checkedLineBreaks = true
        try JSONEncoder().encode(stored).write(to: file(for: track), options: .atomic)
    }
    func load(for track: MusicTrack, refresh: Bool = false) async throws -> LyricsResult {
        try Task.checkCancellation()
        if refresh { discoveredLyrics.removeAll(keepingCapacity: true) }
        if !refresh, let data = try? Data(contentsOf: file(for: track)),
           let cached = try? JSONDecoder().decode(LyricsResult.self, from: data), !cached.document.lines.isEmpty {
            return try await refineLineBreaks(cached, for: track)
        }
        let exact: LyricsResult?
        do {
            exact = try await exactLRCLIB(track)
        } catch {
            try Task.checkCancellation()
            exact = nil
        }
        if let exact, reachesSecondHalf(exact, duration: track.duration) {
            return try await refineLineBreaks(exact, for: track, store: true)
        }
        var partial = exact
        let discovery = try await discoverCandidates(for: track, query: "", providers: LyricProvider.primary)
        var shouldRetry = discovery.incomplete
        let safe = discovery.candidates.filter { $0.hasSyncedLyrics != false && matchScore($0, track: track) != nil }
        var shortlist = Array(safe.prefix(6))
        // Try an additional source if the highest-ranked matches all come from other catalogs.
        var triedProviders = Set(shortlist.map(\.provider))
        shortlist += safe.dropFirst(6).filter { triedProviders.insert($0.provider).inserted }
        for candidate in shortlist {
            try Task.checkCancellation()
            do {
                let result = try await fetch(candidate)
                try Task.checkCancellation()
                if reachesSecondHalf(result, duration: track.duration) {
                    return try await refineLineBreaks(result, for: track, store: true)
                }
                if partial == nil { partial = result }
            } catch {
                try Task.checkCancellation()
                if error is URLError || error is DecodingError { shouldRetry = true }
                if case LyricsError.temporarilyUnavailable = error { shouldRetry = true }
            }
        }

        let extra = try await discoverCandidates(for: track, query: "", providers: LyricProvider.supplementary)
        let matches = extra.candidates.filter { matchScore($0, track: track) != nil }
        let kuwo = matches.filter { $0.provider == LyricProvider.kuwo.rawValue }
        let alternatives = Array(kuwo.prefix(2)) + communityCandidates(from: matches + safe)
        let checked = try await probe(alternatives, stopAtFullMatchFor: track.duration)
        shouldRetry = shouldRetry || extra.incomplete || checked.incomplete
        if let full = checked.hits.first(where: { reachesSecondHalf($0.result, duration: track.duration) }) {
            try? save(full.result, for: track)
            return full.result
        }
        if partial == nil { partial = checked.hits.first?.result }
        if let partial {
            try? save(partial, for: track)
            return partial
        }
        if shouldRetry { throw LyricsError.temporarilyUnavailable }
        throw LyricsError.unavailable("没有找到可信的同步歌词，请搜索并选择版本，或导入 LRC。")
    }

    private func refineLineBreaks(_ baseline: LyricsResult, for track: MusicTrack, store: Bool = false) async throws -> LyricsResult {
        guard baseline.checkedLineBreaks != true,
              baseline.source.hasPrefix("LRCLIB · "), baseline.document.hasLongLineBeforeGap else {
            if store { try? save(baseline, for: track) }
            return baseline
        }
        do {
            let discovery = try await discoverCandidates(for: track, query: "", providers: LyricProvider.primary)
            let alternatives = discovery.candidates.filter {
                $0.provider != LyricProvider.lrclib.rawValue && matchScore($0, track: track) != nil
            }
            var incomplete = discovery.incomplete
            for candidate in alternatives.prefix(6) {
                do {
                    let result = try await fetch(candidate)
                    try Task.checkCancellation()
                    if reachesSecondHalf(result, duration: track.duration),
                       result.document.splitsMergedLines(in: baseline.document) {
                        try? save(result, for: track)
                        return result
                    }
                } catch {
                    try Task.checkCancellation()
                    incomplete = true
                }
            }
            if !incomplete { try? save(baseline, for: track) }
        } catch { try Task.checkCancellation() }
        return baseline
    }

    /// An empty query searches both the full metadata and the shorter catalog title.
    /// Custom queries deliberately retain divergent versions for explicit user selection.
    func searchCandidates(for track: MusicTrack, query: String) async throws -> [LyricCandidate] {
        let discovery = try await discoverCandidates(for: track, query: query, providers: LyricProvider.allCases)
        let songs = discovery.candidates.filter { $0.provider != LyricProvider.amll.rawValue }
        // A catalog ID is not proof of AMLL coverage. Only show verified TTML files.
        let checked = try await probe(communityCandidates(from: discovery.candidates))
        let confirmed = checked.hits.map { hit -> LyricCandidate in
            var entry = hit.candidate
            entry.hasSyncedLyrics = true
            return entry
        }
        if !discovery.successful && confirmed.isEmpty { throw LyricsError.temporarilyUnavailable }
        return ranked(songs + confirmed, for: track)
    }

    private typealias Hit = (candidate: LyricCandidate, result: LyricsResult)

    /// Probe at most two IDs per catalog in parallel. A lower-ranked result never
    /// wins just because it was faster. Cancel outstanding work once it cannot win.
    private func probe(_ candidates: [LyricCandidate], stopAtFullMatchFor duration: Double? = nil)
        async throws -> (hits: [Hit], incomplete: Bool) {
        var incomplete = false
        var hits: [Hit] = []
        await withTaskGroup(of: (Int, Result<LyricsResult, Error>).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask {
                    do { return (index, .success(try await self.fetch(candidate))) }
                    catch { return (index, .failure(error)) }
                }
            }
            var pending = Set(candidates.indices)
            var bestFullIndex: Int?
            var found: [Int: LyricsResult] = [:]
            for await (index, outcome) in group {
                pending.remove(index)
                switch outcome {
                case .success(let result):
                    found[index] = result
                    if let duration, reachesSecondHalf(result, duration: duration) {
                        bestFullIndex = min(bestFullIndex ?? index, index)
                    }
                case .failure(LyricsError.unavailable): break
                case .failure: incomplete = true
                }
                if let bestFullIndex, !pending.contains(where: { $0 < bestFullIndex }) {
                    group.cancelAll()
                    break
                }
            }
            for index in candidates.indices {
                if let result = found[index] { hits.append((candidates[index], result)) }
            }
        }
        try Task.checkCancellation()
        return (hits, incomplete)
    }

    private func discoverCandidates(for track: MusicTrack, query: String, providers: [LyricProvider]) async throws -> (candidates: [LyricCandidate], incomplete: Bool, successful: Bool) {
        let custom = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        let queries = custom.isEmpty ? LyricSearch.queries(title: track.title, artist: track.artist) : [custom]
        let kugouQueries = custom.isEmpty ? LyricSearch.queries(title: track.title, artist: track.artist, artistFirst: true) : [custom]
        let duration = custom.isEmpty ? track.duration : 0
        var found: [String: LyricCandidate] = [:]
        var successfulSource = false
        var incomplete = false
        var unreachableSources = Set<LyricProvider>()
        for index in 0..<max(queries.count, kugouQueries.count) {
            try Task.checkCancellation()
            let available = providers.filter { !unreachableSources.contains($0) }
            if available.isEmpty { break }
            let outcomes = await withTaskGroup(of: (LyricProvider, Result<[LyricCandidate], Error>).self) { group in
                for provider in available {
                    if provider == .amll && index > 0 { continue }
                    let terms = provider == .kugou ? kugouQueries : queries
                    guard terms.indices.contains(index) else { continue }
                    group.addTask { await self.searchOutcome(provider: provider, query: terms[index], duration: duration) }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            try Task.checkCancellation()
            for (provider, result) in outcomes {
                switch result {
                case .success(let entries):
                    successfulSource = true
                    for entry in entries { found[entry.id] = entry }
                case .failure(let error):
                    incomplete = true
                    // A rejected query should still allow the shorter catalog queries.
                    if let error = error as? URLError,
                       [.timedOut, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost].contains(error.code) {
                        unreachableSources.insert(provider)
                    }
                }
            }
        }
        return (ranked(Array(found.values), for: track), incomplete, successfulSource || queries.isEmpty)
    }

    private func ranked(_ entries: [LyricCandidate], for track: MusicTrack) -> [LyricCandidate] {
        // Normalize each candidate once, not on every sorting comparison.
        var scored = entries.map { (song: $0, score: ranking($0, track: track)) }
        scored.sort { left, right in
            if left.score == right.score { return left.song.id < right.song.id }
            return left.score > right.score
        }
        return scored.prefix(120).map { $0.song }
    }

    func fetch(_ candidate: LyricCandidate) async throws -> LyricsResult {
        try Task.checkCancellation()
        if let result = discoveredLyrics[candidate.id] { return result }
        let parts = candidate.id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw LyricsError.unavailable("歌词候选标识无效，请重新搜索。") }
        let id = String(parts[1])
        let text: String?
        let source: String
        switch parts[0] {
        case "netease":
            try validateNumericID(id)
            struct Response: Decodable {
                struct LRC: Decodable { var lyric: String? }
                var lrc: LRC?
                var code: Int?
            }
            let data = try await requestData("https://music.163.com/api/song/lyric", query: [
                .init(name: "id", value: id), .init(name: "lv", value: "-1"),
                .init(name: "kv", value: "-1"), .init(name: "tv", value: "-1")])
            let response = try JSONDecoder().decode(Response.self, from: data)
            if let code = response.code, code != 200 { throw LyricsError.unavailable("网易云暂未提供这首歌的歌词。") }
            text = response.lrc?.lyric
            source = "网易云 · \(id)"
        case "lrclib":
            try validateNumericID(id)
            let data = try await requestData("https://lrclib.net/api/get/\(id)", query: [])
            text = try JSONDecoder().decode(LRCEntry?.self, from: data)?.syncedLyrics
            source = "LRCLIB · \(id)"
        case "qq":
            guard id.range(of: #"^[A-Za-z0-9]{1,32}$"#, options: .regularExpression) != nil else {
                throw LyricsError.unavailable("歌词候选标识无效，请重新搜索。")
            }
            struct Response: Decodable { var code: Int; var lyric: String? }
            let data = try await requestData("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg", query: [
                .init(name: "songmid", value: id), .init(name: "format", value: "json"),
                .init(name: "nobase64", value: "1")
            ])
            let response = try JSONDecoder().decode(Response?.self, from: data)
            if let response, response.code != 0 { throw LyricsError.temporarilyUnavailable }
            text = response?.lyric
            source = "\(LyricProvider.qqMusic.rawValue) · \(id)"
        case "kugou":
            try validateNumericID(id)
            guard let key = candidate.kugouAccessKey, !key.isEmpty, key.utf8.count <= 256 else {
                throw LyricsError.unavailable("歌词候选标识无效，请重新搜索。")
            }
            text = try await fetchKugou(id: id, accessKey: key)
            source = "\(LyricProvider.kugou.rawValue) · \(id)"
        case "kuwo", "amll-am", "amll-ncm":
            try validateNumericID(id)
            let document: LyricDocument?
            if parts[0] == "kuwo" {
                document = try await fetchKuwo(id: id)
                source = "酷我音乐 · \(id)"
            } else {
                let platform = parts[0] == "amll-am" ? "am" : "ncm"
                document = try await fetchAMLL(platform: platform, id: id)
                source = "AMLL · \(platform) · \(id)"
            }
            try Task.checkCancellation()
            guard let document, document.lines.contains(where: { !$0.text.isEmpty && $0.time > 0 }) else {
                throw LyricsError.unavailable("这个版本没有可用的同步歌词，请选择其他候选版本。")
            }
            let result = LyricsResult(document: document, source: source)
            remember(result, id: candidate.id)
            return result
        default: throw LyricsError.unavailable("未知歌词来源，请重新搜索。")
        }
        try Task.checkCancellation()
        guard let result = parsed(text, source: source) else {
            throw LyricsError.unavailable("这个版本没有可用的同步歌词，请选择其他候选版本。")
        }
        remember(result, id: candidate.id)
        return result
    }

    private func validateNumericID(_ id: String) throws {
        guard let value = Int64(id), value > 0 else {
            throw LyricsError.unavailable("歌词候选标识无效，请重新搜索。")
        }
    }
    private func searchOutcome(provider: LyricProvider, query: String, duration: Double) async -> (LyricProvider, Result<[LyricCandidate], Error>) {
        do {
            let entries: [LyricCandidate]
            switch provider {
            case .netease: entries = try await searchNetEase(query)
            case .lrclib: entries = try await searchLRCLIB(query)
            case .qqMusic: entries = try await searchQQMusic(query)
            case .kugou: entries = try await searchKugou(query, duration: duration)
            case .kuwo: entries = try await searchKuwo(query)
            case .amll: entries = try await searchAppleCatalog(query)
            }
            return (provider, .success(entries))
        } catch { return (provider, .failure(error)) }
    }
    private func matchScore(_ candidate: LyricCandidate, track: MusicTrack) -> Double? {
        LyricSearch.score(title: track.title, artist: track.artist, duration: track.duration,
                          candidateTitle: candidate.title, candidateArtist: candidate.artist, candidateDuration: candidate.duration)
    }
    private func ranking(_ candidate: LyricCandidate, track: MusicTrack) -> Double {
        var score = matchScore(candidate, track: track).map { 1000 + $0 } ?? 0
        if LyricSearch.normalized(LyricSearch.titleForSearch(candidate.title)) == LyricSearch.normalized(LyricSearch.titleForSearch(track.title)) { score += 50 }
        if LyricSearch.normalized(candidate.artist) == LyricSearch.normalized(track.artist) { score += 30 }
        if !track.album.isEmpty && LyricSearch.normalized(candidate.album) == LyricSearch.normalized(track.album) { score += 10 }
        if candidate.hasSyncedLyrics == true { score += 15 }
        if candidate.duration > 0 && track.duration > 0 { score += max(0, 10 - abs(candidate.duration - track.duration)) }
        return score
    }
    private func reachesSecondHalf(_ result: LyricsResult, duration: Double) -> Bool {
        // Preserve short lyric documents as a fallback for tracks with long instrumental endings.
        result.document.lines.contains { $0.time >= duration / 2 && $0.time <= duration && !$0.text.isEmpty }
    }

    private func parsed(_ text: String?, source: String) -> LyricsResult? {
        let document = LyricDocument.parse(text ?? "")
        return document.lines.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? .init(document: document, source: source) : nil
    }
    private func remember(_ result: LyricsResult, id: String) {
        if discoveredLyrics.count >= 180 { discoveredLyrics.removeAll(keepingCapacity: true) }
        discoveredLyrics[id] = result
    }
    func requestData(_ base: String, query: [URLQueryItem], timeout: TimeInterval = 7) async throws -> Data {
        try Task.checkCancellation()
        var url = URLComponents(string: base)!
        let host = url.host ?? ""
        if (blockedUntil[host] ?? .distantPast) > Date() { throw LyricsError.temporarilyUnavailable }
        if !query.isEmpty { url.queryItems = query }
        guard let target = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: target, timeoutInterval: timeout)
        if host.hasSuffix(".kuwo.cn") { request.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer") }
        request.setValue("LyricFloat/0.5 (local macOS personal app)", forHTTPHeaderField: "User-Agent")
        if host == "music.163.com" { request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
        if host == "u.y.qq.com" || host == "c.y.qq.com" {
            request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 429 || http.statusCode == 503 {
            let delay = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "60") ?? 60
            blockedUntil[host] = Date().addingTimeInterval(min(3600, max(1, delay)))
            throw LyricsError.temporarilyUnavailable
        }
        if http.statusCode == 404 { return Data("null".utf8) }
        guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }
    private func searchNetEase(_ query: String) async throws -> [LyricCandidate] {
        struct Artist: Decodable { var name: String }
        struct Album: Decodable { var name: String? }
        struct Song: Decodable { var id: Int64; var name: String; var duration: Double?; var artists: [Artist]?; var album: Album? }
        struct Search: Decodable { struct Result: Decodable { var songs: [Song]? }; var result: Result?; var code: Int? }
        let data = try await requestData("https://music.163.com/api/search/get/web", query: [
            .init(name: "s", value: query), .init(name: "type", value: "1"), .init(name: "limit", value: "30")])
        let response = try JSONDecoder().decode(Search.self, from: data)
        if let code = response.code, code != 200 { throw LyricsError.unavailable("网易云搜索暂不可用。") }
        return (response.result?.songs ?? []).prefix(30).map {
            .init(id: "netease:\($0.id)", title: $0.name, artist: ($0.artists ?? []).map(\.name).joined(separator: " & "),
                  album: $0.album?.name ?? "", duration: ($0.duration ?? 0) / 1000, provider: LyricProvider.netease.rawValue, hasSyncedLyrics: nil)
        }
    }
    private func searchQQMusic(_ query: String) async throws -> [LyricCandidate] {
        struct Song: Decodable {
            struct Singer: Decodable { let name: String }
            struct Album: Decodable { let name: String? }
            let mid: String
            let title: String
            let interval: Double
            let album: Album?
            let singer: [Singer]
        }
        struct Response: Decodable {
            struct Payload: Decodable {
                struct Body: Decodable {
                    struct Songs: Decodable { let list: [Song]? }
                    let song: Songs?
                }
                struct SearchData: Decodable { let body: Body }
                let code: Int
                let data: SearchData?
            }
            let code: Int
            let req: Payload?
        }

        let payload: [String: Any] = ["req": [
            "module": "music.search.SearchCgiService",
            "method": "DoSearchForQQMusicDesktop",
            "param": ["num_per_page": 30, "page_num": 1, "query": query, "search_type": 0]
        ]]
        let request = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let data = try await requestData("https://u.y.qq.com/cgi-bin/musicu.fcg", query: [
            .init(name: "data", value: String(decoding: request, as: UTF8.self))
        ])
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.code == 0, let search = response.req, search.code == 0, let body = search.data?.body else {
            throw LyricsError.temporarilyUnavailable
        }
        return (body.song?.list ?? []).prefix(30).map {
            .init(id: "qq:\($0.mid)", title: $0.title, artist: $0.singer.map(\.name).joined(separator: " & "),
                  album: $0.album?.name ?? "", duration: $0.interval, provider: LyricProvider.qqMusic.rawValue, hasSyncedLyrics: nil)
        }
    }

    private func searchKugou(_ query: String, duration: Double) async throws -> [LyricCandidate] {
        struct Entry: Decodable {
            let id: String?
            let accesskey: String?
            let song: String?
            let singer: String?
            let duration: Double?
        }
        struct Response: Decodable {
            let status: Int
            let candidates: [Entry]?
        }
        let milliseconds = (0...86_400).contains(duration) ? Int((duration * 1000).rounded()) : 0
        let data = try await requestData("https://lyrics.kugou.com/search", query: [
            .init(name: "ver", value: "1"), .init(name: "client", value: "pc"), .init(name: "man", value: "yes"),
            .init(name: "keyword", value: query), .init(name: "duration", value: String(milliseconds)), .init(name: "hash", value: "")
        ])
        guard let response = try JSONDecoder().decode(Response?.self, from: data) else { return [] }
        guard response.status == 200 else { throw LyricsError.temporarilyUnavailable }
        return (response.candidates ?? []).prefix(30).compactMap { entry in
            guard let id = entry.id, let number = Int64(id), number > 0,
                  let key = entry.accesskey, !key.isEmpty, key.utf8.count <= 256,
                  let title = entry.song, !title.isEmpty else { return nil }
            return .init(id: "kugou:\(id)", title: title, artist: entry.singer ?? "", album: "",
                         duration: (entry.duration ?? 0) / 1000, provider: LyricProvider.kugou.rawValue,
                         hasSyncedLyrics: nil, kugouAccessKey: key)
        }
    }

    private func fetchKugou(id: String, accessKey: String) async throws -> String? {
        struct Response: Decodable {
            let status: Int
            let content: String?
        }
        let data = try await requestData("https://lyrics.kugou.com/download", query: [
            .init(name: "ver", value: "1"), .init(name: "client", value: "pc"), .init(name: "id", value: id),
            .init(name: "accesskey", value: accessKey), .init(name: "fmt", value: "lrc"), .init(name: "charset", value: "utf8")
        ])
        guard let response = try JSONDecoder().decode(Response?.self, from: data) else { return nil }
        if response.status == 404 { return nil }
        guard response.status == 200 else { throw LyricsError.temporarilyUnavailable }
        guard let content = response.content else { return nil }
        guard let decoded = Data(base64Encoded: content), let text = String(data: decoded, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
    }

    private struct LRCEntry: Decodable {
        var id: Int64
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var syncedLyrics: String?
        var instrumental: Bool?
    }
    private func candidate(_ entry: LRCEntry) -> LyricCandidate {
        let id = "lrclib:\(entry.id)"
        let result = entry.instrumental == true ? nil : parsed(entry.syncedLyrics, source: "LRCLIB · \(entry.id)")
        if let result { remember(result, id: id) }
        return .init(id: id, title: entry.trackName ?? "", artist: entry.artistName ?? "", album: entry.albumName ?? "",
                     duration: entry.duration ?? 0, provider: LyricProvider.lrclib.rawValue, hasSyncedLyrics: result != nil)
    }
    private func searchLRCLIB(_ query: String) async throws -> [LyricCandidate] {
        // Public documented endpoints: https://lrclib.net/docs — no account or publishing token needed.
        let data = try await requestData("https://lrclib.net/api/search", query: [.init(name: "q", value: query)])
        return try JSONDecoder().decode([LRCEntry].self, from: data).prefix(30).map(candidate)
    }
    private func exactLRCLIB(_ track: MusicTrack) async throws -> LyricsResult? {
        guard track.duration.isFinite, (1...3600).contains(track.duration) else { return nil }
        let data = try await requestData("https://lrclib.net/api/get", query: [
            .init(name: "track_name", value: track.title), .init(name: "artist_name", value: track.artist),
            .init(name: "album_name", value: track.album), .init(name: "duration", value: String(Int(track.duration.rounded())))])
        guard let entry = try JSONDecoder().decode(LRCEntry?.self, from: data), entry.instrumental != true,
              matchScore(candidate(entry), track: track) != nil else { return nil }
        return parsed(entry.syncedLyrics, source: "LRCLIB · \(entry.id)")
    }
}
