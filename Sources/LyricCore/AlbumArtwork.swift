import Foundation

public struct AlbumArtworkHistory {
    private struct Entry {
        let track: String
        let album: String?
        let fingerprint: Data
    }

    private var entries: [Entry] = []

    public init() {}

    public mutating func accept(_ fingerprint: Data, forTrack track: String, album: String?) -> Bool {
        let matches = entries.filter { $0.fingerprint == fingerprint }
        guard matches.isEmpty || matches.contains(where: {
            $0.track == track || (album != nil && $0.album == album)
        }) else { return false }

        entries.removeAll { $0.track == track }
        entries.append(Entry(track: track, album: album, fingerprint: fingerprint))
        if entries.count > 32 { entries.removeFirst() }
        return true
    }
}
