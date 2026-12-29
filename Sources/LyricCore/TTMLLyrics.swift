import Foundation

/// Read the lead vocal from AMLL TTML. Word spans belong to the same displayed line.
public final class TTMLLyrics: NSObject, XMLParserDelegate {
    private var entries: [(Double, String)] = []
    private var inBody = false
    private var inLine = false
    private var ignoredDepth = 0
    private var start: Double?
    private var text = ""

    public static func parse(_ data: Data) -> LyricDocument? {
        guard data.count <= 2_000_000, let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { return nil }
        let reader = TTMLLyrics()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.entries.isEmpty else { return nil }
        return LyricDocument.timedLines(reader.entries)
    }

    private static func seconds(_ raw: String?) -> Double? {
        guard var value = raw else { return nil }
        let milliseconds = value.hasSuffix("ms")
        if milliseconds { value.removeLast(2) }
        else if value.hasSuffix("s") { value.removeLast() }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), !milliseconds || parts.count == 1 else { return nil }
        var result = 0.0
        for (index, part) in parts.enumerated() {
            guard let n = Double(part), n.isFinite, n >= 0, index == 0 || n < 60 else { return nil }
            result = result * 60 + n
        }
        if milliseconds { result /= 1000 }
        return result < 86_400 ? result : nil
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                       qualifiedName: String?, attributes: [String: String]) {
        if ignoredDepth > 0 { ignoredDepth += 1; return }
        if name == "body" { inBody = true }
        guard inBody else { return }
        let role = attributes["ttm:role"] ?? attributes["role"] ?? ""
        if ["x-bg", "x-translation", "x-roman"].contains(role) {
            ignoredDepth = 1
        } else if name == "p" {
            inLine = true
            start = Self.seconds(attributes["begin"])
            text = ""
        } else if inLine && name == "span" && start == nil {
            start = Self.seconds(attributes["begin"])
        } else if inLine && name == "br" { text += " " }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inLine && ignoredDepth == 0 { text += string }
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if ignoredDepth > 0 { ignoredDepth -= 1; return }
        if name == "body" { inBody = false }
        guard inLine, name == "p" else { return }
        inLine = false
        let line = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if let start, !line.isEmpty { entries.append((start, line)) }
    }
}
