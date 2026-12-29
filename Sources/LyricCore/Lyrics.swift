import Foundation

public struct LyricLine: Equatable, Codable {
    public let time: Double
    public let text: String
}
public struct LyricDocument: Codable {
    public var lines: [LyricLine]
    public static func parse(_ text: String) -> LyricDocument {
        let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):([0-5]\d)(?:[.:](\d{1,3}))?\]"#)
        let word = try! NSRegularExpression(pattern: #"<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>"#)
        let offsetPattern = try! NSRegularExpression(pattern: #"(?i)\[offset:([+-]?\d+)\]"#)
        let whole = text as NSString
        var offset = 0.0
        if let m = offsetPattern.firstMatch(in: text, range: NSRange(location: 0, length: whole.length)) {
            offset = (Double(whole.substring(with: m.range(at: 1))) ?? 0) / 1000
        }
        var entries: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = stamp.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last, matches.first?.range.location == 0 else { continue }
            let content = ns.substring(from: NSMaxRange(last.range))
            let cleaned = word.stringByReplacingMatches(in: content, range: NSRange(content.startIndex..., in: content), withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
            for m in matches {
                let minute = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let second = Double(ns.substring(with: m.range(at: 2))) ?? 0
                let fraction = m.range(at: 3).location == NSNotFound ? 0 : Double("0." + ns.substring(with: m.range(at: 3))) ?? 0
                entries.append((max(0, minute * 60 + second + fraction - offset), cleaned))
            }
        }
        return timedLines(entries)
    }

    /// Stable sorting keeps translations in their original order at the same timestamp.
    public static func timedLines(_ entries: [(Double, String)]) -> LyricDocument {
        let entries = entries.filter { $0.0.isFinite && $0.0 >= 0 }.sorted { $0.0 < $1.0 }
        var lines: [LyricLine] = []
        for entry in entries {
            if let last = lines.last, abs(last.time - entry.0) < 0.001 {
                if !entry.1.isEmpty && !last.text.components(separatedBy: "\n").contains(entry.1) {
                    lines[lines.count - 1] = .init(time: last.time, text: [last.text, entry.1].filter { !$0.isEmpty }.joined(separator: "\n"))
                }
            } else { lines.append(.init(time: entry.0, text: entry.1)) }
        }
        return .init(lines: lines)
    }
    public func lineIndex(at position: Double) -> Int? {
        guard position.isFinite, !lines.isEmpty, position >= lines[0].time else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }
    public func lineProgress(at position: Double, index: Int?, duration: Double) -> Double? {
        guard let index, lines.indices.contains(index), !lines[index].text.isEmpty, position.isFinite else { return nil }
        let start = lines[index].time
        let end = inferredEnd(of: index, duration: duration) ?? nextBoundary(after: index, duration: duration)
        guard end.isFinite, end > start else { return nil }
        return min(1, max(0, (position - start) / (end - start)))
    }

    public func isInferredInstrumental(at position: Double, index: Int, duration: Double) -> Bool {
        guard let end = inferredEnd(of: index, duration: duration) else { return false }
        return position >= end && position < nextBoundary(after: index, duration: duration)
    }

    private func nextBoundary(after index: Int, duration: Double) -> Double {
        index + 1 < lines.count ? lines[index + 1].time : duration
    }

    private func inferredEnd(of index: Int, duration: Double) -> Double? {
        guard lines.indices.contains(index), !lines[index].text.isEmpty else { return nil }
        // A blank LRC cue already supplies an explicit end for the preceding line.
        if index + 1 < lines.count && lines[index + 1].text.isEmpty { return nil }
        let line = lines[index]
        let end = nextBoundary(after: index, duration: duration)
        let estimate = max(5, 2.5 + Double(line.text.count) * 0.25)
        guard end.isFinite, end - line.time >= max(12, estimate + 4) else { return nil }
        return line.time + estimate
    }

    public var hasLongLineBeforeGap: Bool {
        zip(lines, lines.dropFirst()).contains { line, next in
            line.text.count >= 16 && !next.text.isEmpty && next.time - line.time >= 12
        }
    }

    public func splitsMergedLines(in original: LyricDocument) -> Bool {
        for (line, next) in zip(original.lines, original.lines.dropFirst())
        where line.text.count >= 16 && !next.text.isEmpty && next.time - line.time >= 12 {
            let target = LyricSearch.normalized(line.text)
            guard let first = lines.firstIndex(where: { abs($0.time - line.time) <= 0.75 }),
                  !target.isEmpty else { continue }
            var combined = ""
            for (offset, part) in lines[first...].prefix(4).enumerated() {
                guard part.time < next.time - 0.75, !part.text.isEmpty else { break }
                combined += LyricSearch.normalized(part.text)
                if combined == target && offset > 0 { return true }
                guard combined != target, target.hasPrefix(combined) else { break }
            }
        }
        return false
    }
}
public struct PlaybackSample {
    public let position: Double
    public let playing: Bool
    public let capturedAt: Double
    public let duration: Double
    public init(position: Double, playing: Bool, capturedAt: Double, duration: Double) {
        self.position = position; self.playing = playing; self.capturedAt = capturedAt; self.duration = duration
    }
    public func projected(at now: Double) -> Double {
        let value = max(0, position) + (playing ? min(1.5, max(0, now - capturedAt)) : 0)
        return duration > 0 ? min(duration, value) : value
    }
}
public enum TrackMatcher {
    public static func score(title: String, artist: String, duration: Double,
                             candidateTitle: String, candidateArtist: String, candidateDuration: Double) -> Double? {
        guard normalize(searchTitle(title)) == normalize(searchTitle(candidateTitle)),
              !normalize(title).isEmpty, !normalize(artist).isEmpty else { return nil }
        let first = artist.components(separatedBy: CharacterSet(charactersIn: "&,、;/")).map(normalize).filter { !$0.isEmpty }
        let second = candidateArtist.components(separatedBy: CharacterSet(charactersIn: "&,、;/")).map(normalize)
        guard normalize(artist) == normalize(candidateArtist) || first.contains(where: { second.contains($0) }) else { return nil }
        let delta = abs(duration - candidateDuration)
        guard duration > 0, candidateDuration > 0, delta <= 4 else { return nil }
        return 100 - delta * 5
    }
    public static func searchTitle(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)\s*[\(\[][^\)\]]*remaster[^\)\]]*[\)\]]|\s*[-–]\s*(?:\d{4}\s*)?remaster(?:ed)?(?:\s*\d{4})?"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func normalize(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simplified.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
}
