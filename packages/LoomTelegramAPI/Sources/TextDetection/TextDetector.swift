import Foundation
#if !canImport(Darwin)
import LoomCore
#endif

public struct DetectedLink: Equatable {
    public let range: Range<Int>
    public let url: String?
}

public enum TextDetector {
    public static func webAddress(_ written: String) -> String {
        let hasScheme = written.contains("://") && !written.prefix(while: { $0 != ":" }).contains(where: { ".?/#".contains($0) })
        return hasScheme ? written : "https://" + written
    }

    static func address(_ written: String) -> String? {
        let web = webAddress(written)
        let complete: String
        if written.lowercased().hasPrefix("mailto:") || web == written {
            complete = written
        } else if let sign = written.firstIndex(of: "@"), !written[..<sign].contains(where: { "/?#".contains($0) }) {
            complete = "mailto:" + written
        } else {
            complete = web
        }
        return URL(string: complete)?.absoluteString
    }

    #if canImport(Darwin)
    public static func links(in text: String) -> [DetectedLink] {
        guard mayHoldLink(text) else { return [] }
        let end = ProcessInfo.processInfo.systemUptime + longestSearch
        return systemLinks(in: text) { ProcessInfo.processInfo.systemUptime >= end }
    }

    public static func firstLink(in text: String) -> Range<Int>? {
        guard mayHoldLink(text) else { return nil }
        return detector?.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)).flatMap(detected)?.range
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static let longestSearch: TimeInterval = 10

    static func systemLinks(in text: String, until isOver: () -> Bool) -> [DetectedLink] {
        let units = Array(text.utf16)
        var found: [DetectedLink] = []
        detector?.enumerateMatches(in: String(utf16CodeUnits: units, count: units.count), options: .reportProgress, range: NSRange(location: 0, length: units.count)) { result, _, stop in
            if let match = result.flatMap(detected) { found.append(match) }
            if isOver() { stop.pointee = true }
        }
        return found
    }

    static func mayHoldLink(_ text: String) -> Bool {
        var followsMark = false
        for unit in text.utf16 {
            if followsMark, unit > 0x20 { return true }
            switch unit {
            case 0x2E, 0x3A, 0x40, 0x2024, 0x3002, 0xFE52, 0xFE55, 0xFE6B, 0xFF0E, 0xFF1A, 0xFF20, 0xFF61: followsMark = true
            default: followsMark = false
            }
        }
        return false
    }

    private static func detected(_ result: NSTextCheckingResult) -> DetectedLink? {
        guard result.resultType == .link else { return nil }
        return DetectedLink(range: result.range.location ..< result.range.location + result.range.length, url: result.url?.absoluteString)
    }
    #else
    public static func links(in text: String) -> [DetectedLink] {
        let source = text as NSString
        return detectedTextLinks(in: text).map(\.range).filter { $0.length > 0 }.map { range in
            DetectedLink(range: range.location ..< range.location + range.length, url: address(source.substring(with: range)))
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public static func firstLink(in text: String) -> Range<Int>? {
        links(in: text).first?.range
    }
    #endif
}
