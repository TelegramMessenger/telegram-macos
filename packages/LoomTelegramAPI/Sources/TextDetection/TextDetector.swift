import Foundation
#if !canImport(Darwin)
import LoomCore
#endif

public struct DetectedText: Equatable {
    public enum Kind {
        case link
        case phoneNumber
    }

    public let kind: Kind
    public let range: Range<Int>
    public let url: String?
}

public enum TextDetector {
    static func portableMatches(in text: String, links: [NSRange], phoneNumbers: Bool) -> [DetectedText] {
        let source = text as NSString
        let found = links.filter { $0.length > 0 }.map { range in
            DetectedText(kind: .link, range: range.location ..< range.location + range.length, url: address(source.substring(with: range)))
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        guard phoneNumbers else { return found }
        var merged: [DetectedText] = []
        var next = 0
        for range in PhoneNumberScanner.ranges(in: text) {
            while next < found.count, found[next].range.upperBound <= range.lowerBound {
                merged.append(found[next])
                next += 1
            }
            if next == found.count || !found[next].range.overlaps(range) {
                merged.append(DetectedText(kind: .phoneNumber, range: range, url: nil))
            }
        }
        return merged + found[next...]
    }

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
    public static func matches(in text: String, links: Bool, phoneNumbers: Bool) -> [DetectedText] {
        guard phoneNumbers || mayHoldLink(text) else { return [] }
        let end = ProcessInfo.processInfo.systemUptime + longestSearch
        return systemMatches(in: text, links: links, phoneNumbers: phoneNumbers) { ProcessInfo.processInfo.systemUptime >= end }
    }

    public static func firstLink(in text: String) -> Range<Int>? {
        guard mayHoldLink(text) else { return nil }
        return linkDetector?.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)).flatMap(detected)?.range
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let phoneNumberDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    private static let combinedDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue)

    private static let longestSearch: TimeInterval = 10

    static func systemMatches(in text: String, links: Bool, phoneNumbers: Bool, until isOver: () -> Bool) -> [DetectedText] {
        guard let detector = detector(links: links, phoneNumbers: phoneNumbers) else { return [] }
        let units = Array(text.utf16)
        var found: [DetectedText] = []
        detector.enumerateMatches(in: String(utf16CodeUnits: units, count: units.count), options: .reportProgress, range: NSRange(location: 0, length: units.count)) { result, _, stop in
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

    private static func detector(links: Bool, phoneNumbers: Bool) -> NSDataDetector? {
        switch (links, phoneNumbers) {
        case (true, true): return combinedDetector
        case (true, false): return linkDetector
        case (false, true): return phoneNumberDetector
        case (false, false): return nil
        }
    }

    private static func detected(_ result: NSTextCheckingResult) -> DetectedText? {
        guard result.resultType == .link || result.resultType == .phoneNumber else { return nil }
        return DetectedText(kind: result.resultType == .link ? .link : .phoneNumber,
                            range: result.range.location ..< result.range.location + result.range.length, url: result.url?.absoluteString)
    }
    #else
    public static func matches(in text: String, links: Bool, phoneNumbers: Bool) -> [DetectedText] {
        portableMatches(in: text, links: links ? detectedTextLinks(in: text).map(\.range) : [], phoneNumbers: phoneNumbers)
    }

    public static func firstLink(in text: String) -> Range<Int>? {
        matches(in: text, links: true, phoneNumbers: false).first?.range
    }
    #endif
}
