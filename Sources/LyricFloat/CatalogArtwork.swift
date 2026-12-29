import LyricCore
import Foundation

enum CatalogArtwork {
    struct Response: Decodable {
        let results: [Song]
    }

    struct Song: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Double?
        let artworkUrl100: String?

        private func normalizedName(_ name: String) -> String {
            let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            // Foundation leaves 嶽 unchanged even in artist names such as 張震嶽.
            let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
            return simplified.replacingOccurrences(of: "嶽", with: "岳")
        }

        private func matches(_ name: String, _ expected: String) -> Bool {
            name == expected || normalizedName(name) == normalizedName(expected)
        }

        private func matchesAlbum(_ album: String, track: MusicTrack) -> Bool {
            if matches(album, track.album) { return true }
            // Relax album spelling only for closely timed recordings.
            guard let trackTimeMillis, track.duration > 0,
                  abs(trackTimeMillis / 1000 - track.duration) <= 1 else { return false }
            let actual = normalizedName(album)
            let expected = normalizedName(track.album)
            if LyricSearch.removingEnglishAlias(from: actual) == expected ||
                LyricSearch.removingEnglishAlias(from: expected) == actual {
                return true
            }
            func base(_ value: String) -> String {
                normalizedName(value).replacingOccurrences(of: #" - single$"#, with: "", options: .regularExpression)
            }
            return base(album) == base(track.album) && base(album) == normalizedName(track.title)
        }

        func imageURL(for track: MusicTrack) -> URL? {
            guard let trackName, let artistName, let collectionName, let artworkUrl100,
                  matches(trackName, track.title),
                  matches(artistName, track.artist),
                  matchesAlbum(collectionName, track: track),
                  let url = URL(string: artworkUrl100), url.scheme == "https",
                  url.host?.hasSuffix(".mzstatic.com") == true else { return nil }
            if let trackTimeMillis, track.duration > 0, abs(trackTimeMillis / 1000 - track.duration) > 4 {
                return nil
            }
            return URL(string: artworkUrl100.replacingOccurrences(of: "/100x100bb.", with: "/300x300bb."))
        }
    }

    static func fetch(for track: MusicTrack, session: URLSession = .shared) async throws -> Data? {
        guard !track.title.isEmpty, !track.artist.isEmpty, !track.album.isEmpty else { return nil }
        let region = Locale.current.region?.identifier.lowercased() ?? "us"
        let hasHan = (track.title + track.artist).range(of: #"\p{Han}"#, options: .regularExpression) != nil
        var countries = hasHan ? ["tw", "cn"] : []
        for country in [region, "us"] where !countries.contains(country) {
            countries.append(country)
        }
        var lastFailure: Error?
        for country in countries {
            try Task.checkCancellation()
            var query = URLComponents(string: "https://itunes.apple.com/search")!
            query.queryItems = [
                URLQueryItem(name: "term", value: "\(track.artist) \(track.title)"),
                URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "limit", value: "15"),
                URLQueryItem(name: "country", value: country)
            ]
            guard let url = query.url else { return nil }
            do {
                let data = try await download(url, session: session, timeout: 3)
                let response = try JSONDecoder().decode(Response.self, from: data)
                guard let image = response.results.lazy.compactMap({ $0.imageURL(for: track) }).first else { continue }
                try Task.checkCancellation()
                return try await download(image, session: session, timeout: 5, image: true)
            } catch {
                try Task.checkCancellation()
                lastFailure = error
            }
        }
        if let lastFailure { throw lastFailure }
        return nil
    }

    private static func download(_ url: URL, session: URLSession, timeout: TimeInterval, image: Bool = false) async throws -> Data {
        let (bytes, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: timeout))
        guard (response as? HTTPURLResponse)?.statusCode == 200, !bytes.isEmpty else {
            throw URLError(.badServerResponse)
        }
        if image && response.mimeType?.hasPrefix("image/") != true {
            throw URLError(.cannotDecodeContentData)
        }
        return bytes
    }
}
