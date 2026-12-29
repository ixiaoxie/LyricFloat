import Foundation
import LyricCore

extension LyricsService {
    // Kuwo may send numeric fields as strings and single-quoted JSON.
    private struct NumberValue: Decodable {
        let value: Double
        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            if let number = try? field.decode(Double.self) { value = number }
            else { value = Double((try? field.decode(String.self)) ?? "") ?? .nan }
        }
    }

    func searchKuwo(_ query: String) async throws -> [LyricCandidate] {
        struct Song: Decodable {
            let MUSICRID, NAME, SONGNAME, ARTIST, ALBUM: String?
            let DURATION: NumberValue?
        }
        struct Response: Decodable { let abslist: [Song]? }
        let data = try await requestData("https://search.kuwo.cn/r.s", query: [
            .init(name: "all", value: query), .init(name: "ft", value: "music"),
            .init(name: "client", value: "kt"), .init(name: "pn", value: "0"),
            .init(name: "rn", value: "30"), .init(name: "encoding", value: "utf8"),
            .init(name: "rformat", value: "json"), .init(name: "mobi", value: "1")
        ], timeout: 3)
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let response = try decoder.decode(Response?.self, from: data)
        return (response?.abslist ?? []).prefix(30).compactMap { song in
            guard let raw = song.MUSICRID,
                  let id = Int64(raw.hasPrefix("MUSIC_") ? String(raw.dropFirst(6)) : raw), id > 0,
                  let title = song.SONGNAME ?? song.NAME, !title.isEmpty else { return nil }
            let duration = song.DURATION?.value ?? 0
            return LyricCandidate(id: "kuwo:\(id)", title: title, artist: song.ARTIST ?? "",
                                  album: song.ALBUM ?? "", duration: (0...86_400).contains(duration) ? duration : 0,
                                  provider: LyricProvider.kuwo.rawValue, hasSyncedLyrics: nil)
        }
    }

    func fetchKuwo(id: String) async throws -> LyricDocument? {
        struct Line: Decodable { let time: NumberValue?; let lineLyric: String? }
        struct Payload: Decodable { let lrclist: [Line]? }
        struct Response: Decodable { let data: Payload? }
        let data = try await requestData("https://www.kuwo.cn/openapi/v1/www/lyric/getlyric", query: [
            .init(name: "musicId", value: id), .init(name: "httpsStatus", value: "1")
        ], timeout: 4)
        guard data.count <= 2_000_000,
              let rows = try JSONDecoder().decode(Response?.self, from: data)?.data?.lrclist else { return nil }
        return LyricDocument.timedLines(rows.compactMap { row in
            guard let time = row.time?.value, (0..<86_400).contains(time), let text = row.lineLyric else { return nil }
            return (time, text.trimmingCharacters(in: .whitespacesAndNewlines))
        })
    }

    // Music's persistentID is local to the library. Resolve a public catalog trackId
    // and apply the same title, artist, version and duration checks as other sources.
    func searchAppleCatalog(_ query: String) async throws -> [LyricCandidate] {
        struct Song: Decodable {
            let trackId: Int64?
            let trackName, artistName, collectionName: String?
            let trackTimeMillis: Double?
        }
        struct Response: Decodable { let results: [Song] }
        let hasHan = query.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let region = hasHan ? "cn" : (Locale.current.region?.identifier.lowercased() ?? "us")
        let data = try await requestData("https://itunes.apple.com/search", query: [
            .init(name: "term", value: query), .init(name: "country", value: region),
            .init(name: "entity", value: "song"), .init(name: "limit", value: "15")
        ], timeout: 3)
        return try JSONDecoder().decode(Response.self, from: data).results.prefix(15).compactMap { song in
            guard let id = song.trackId, id > 0, let title = song.trackName, !title.isEmpty,
                  let artist = song.artistName, let ms = song.trackTimeMillis, (1...86_400_000).contains(ms) else { return nil }
            return LyricCandidate(id: "amll-am:\(id)", title: title, artist: artist,
                                  album: song.collectionName ?? "", duration: ms / 1000,
                                  provider: LyricProvider.amll.rawValue, hasSyncedLyrics: nil)
        }
    }

    func communityCandidates(from matches: [LyricCandidate]) -> [LyricCandidate] {
        let apple = matches.filter { $0.provider == LyricProvider.amll.rawValue }
        let netEase = matches.filter { $0.provider == LyricProvider.netease.rawValue }
        return Array(apple.prefix(2)) + netEase.prefix(2).map { song in
            var candidate = song
            candidate.id = "amll-ncm:" + song.id.dropFirst("netease:".count)
            candidate.provider = LyricProvider.amll.rawValue
            return candidate
        }
    }

    func fetchAMLL(platform: String, id: String) async throws -> LyricDocument? {
        let base = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/refs/heads/main"
        let data = try await requestData("\(base)/\(platform)-lyrics/\(id).ttml", query: [], timeout: 3)
        return TTMLLyrics.parse(data)
    }
}
