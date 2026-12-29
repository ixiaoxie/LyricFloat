import Foundation

public struct AlbumArtworkHistory {
    private struct Entry {
        let track: String
        let album: String?
        let fingerprint: Data
    }

    private var entries: [Entry] = []

    public init() {}

    // Music and the catalog may resize or recompress the same 32 x 32 RGBA sample.
    private func sameCover(_ left: Data, _ right: Data) -> Bool {
        if left == right { return true }
        guard left.count == 4096, right.count == left.count else { return false }
        var difference = 0
        let budget = 32 * 32 * 3 * 6
        for (a, b) in zip(left, right) {
            difference += abs(Int(a) - Int(b))
            if difference > budget { return false }
        }
        return true
    }

    public mutating func accept(_ fingerprint: Data, forTrack track: String, album: String?) -> Bool {
        let matches = entries.filter { sameCover($0.fingerprint, fingerprint) }
        guard matches.isEmpty || matches.contains(where: {
            $0.track == track || (album != nil && $0.album == album)
        }) else { return false }

        record(fingerprint, forTrack: track, album: album)
        return true
    }

    public mutating func record(_ fingerprint: Data, forTrack track: String, album: String?) {
        entries.removeAll { $0.track == track }
        entries.append(Entry(track: track, album: album, fingerprint: fingerprint))
        if entries.count > 32 { entries.removeFirst() }
    }
}
