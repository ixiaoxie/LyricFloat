import Foundation

/// Discovery normalizes catalog annotations while retaining recording versions.
/// A movie credit can differ between catalogs; a recording version cannot.
public enum LyricSearch {
    public static func titleForSearch(_ title: String) -> String {
        let text = TrackMatcher.searchTitle(title)
        let brackets = try! NSRegularExpression(pattern: #"[（(\[]([^）)\]]*)[）)\]]"#)
        var result = text
        for match in brackets.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let content = (text as NSString).substring(with: match.range(at: 1))
            if isPromotion(content), let range = Range(match.range, in: result) { result.removeSubrange(range) }
        }
        if let range = result.range(of: #"\s+[-–—]\s+"#, options: .regularExpression), isPromotion(String(result[range.upperBound...])) {
            result = String(result[..<range.lowerBound])
        }
        result = removingEnglishAlias(from: result)
        return result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func queries(title: String, artist: String, artistFirst: Bool = false) -> [String] {
        let raw = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }
        let cleaned = titleForSearch(raw)
        func term(_ title: String, _ artist: String) -> String {
            let name = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return title }
            return artistFirst ? "\(name) - \(title)" : "\(title) \(name)"
        }
        var seen = Set<String>()
        return [term(raw, artist), term(cleaned, artistForSearch(artist)), cleaned].compactMap {
            let value = String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
            return !value.isEmpty && seen.insert(value).inserted ? value : nil
        }
    }

    public static func score(title: String, artist: String, duration: Double,
                             candidateTitle: String, candidateArtist: String, candidateDuration: Double) -> Double? {
        let expected = normalized(titleForSearch(title)), actual = normalized(titleForSearch(candidateTitle))
        guard !expected.isEmpty, expected == actual,
              duration.isFinite, candidateDuration.isFinite, duration > 0, candidateDuration > 0,
              abs(duration - candidateDuration) <= 6 else { return nil }
        let a = normalized(artistForSearch(artist))
        let b = normalized(artistForSearch(candidateArtist))
        guard !a.isEmpty, !b.isEmpty else { return nil }
        let separators = CharacterSet(charactersIn: "&,、;/")
        let first = artist.components(separatedBy: separators).map { normalized(artistForSearch($0)) }.filter { !$0.isEmpty }
        let second = candidateArtist.components(separatedBy: separators).map { normalized(artistForSearch($0)) }.filter { !$0.isEmpty }
        guard a == b || !Set(first).isDisjoint(with: second) else { return nil }
        return 100 - abs(duration - candidateDuration) * 3 + (a == b ? 5 : 0)
    }

    public static func normalized(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simplified.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    private static func artistForSearch(_ artist: String) -> String {
        let name = removingEnglishAlias(from: artist)
        switch normalized(name) {
        case "jolin蔡依林", "jolintsai蔡依林", "jolintsai": return "蔡依林"
        case "椅子乐团thechairs", "thechairs椅子乐团", "thechairs": return "椅子乐团"
        default: return name
        }
    }

    public static func removingEnglishAlias(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let suffix = trimmed.range(of: #"(?<=\p{Han})\s*[(（]([A-Za-z][A-Za-z\s'’.!,?&-]*)[)）]$"#, options: .regularExpression),
              !hasRecordingMarker(String(trimmed[suffix])) else { return trimmed }
        return String(trimmed[..<suffix.lowerBound])
    }

    private static func hasRecordingMarker(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(live|deluxe|edition|anniversary|expanded|bonus|special|tour|concert|remix|mix|version|acoustic|demo|edit|instrumental|karaoke|cover|unplugged|remaster(?:ed)?|mono|stereo|re-recorded|session|take|alternate|reprise|extended|radio|original|sped|slowed|short|ver)\b|现场|重混|伴奏|翻唱|演唱会|版本"#,
                   options: .regularExpression) != nil
    }

    private static func isPromotion(_ text: String) -> Bool {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        if hasRecordingMarker(simplified) { return false }
        let chinese = simplified.range(of: #"(电影|电视剧|电视|影视|动画|网剧|剧集).*?(主题曲|片尾曲|片头曲|插曲|推广曲|宣传曲)"#, options: .regularExpression) != nil
        let english = simplified.range(of: #"(?i)^\s*(?:from\s+[\"“].+[\"”]|(?:theme\s+)?from\s+(?:the\s+)?(?:motion picture|movie|film|tv series|soundtrack)\b.*)\s*$"#, options: .regularExpression) != nil
        return chinese || english
    }
}
