import Foundation
import LoomCore; import LoomUI

public extension LoomCaptionSpans {
    static func emphasized(_ caption: LoomCaptionSpans, font: LoomFont) -> LoomCaptionSpans {
        let markers = boldMarkers(caption.spans)
        func shifted(_ position: Int) -> Int {
            position - markers.reduce(0) { $0 + max(0, min(NSMaxRange($1), position) - $1.location) }
        }
        let formats = caption.formats.compactMap { item -> (range: NSRange, format: LoomCaptionSpans.Format)? in
            let lower = shifted(item.range.location)
            let upper = shifted(NSMaxRange(item.range))
            return lower < upper ? (NSRange(location: lower, length: upper - lower), item.format) : nil
        }
        return LoomCaptionSpans(spans: emphasized(caption.spans, font: font), formats: formats)
    }

    private static func boldMarkers(_ spans: [LoomCoreTextBackend.Label.Span]) -> [NSRange] {
        boldMarkers(spans.map(\.text).joined() as NSString)
    }

    static func boldMarkers(_ string: NSString) -> [NSRange] {
        var markers: [NSRange] = []
        var cursor = 0
        while cursor < string.length {
            let marker = string.range(of: "**", range: NSRange(location: cursor, length: string.length - cursor))
            guard marker.location != NSNotFound else { break }
            markers.append(marker)
            cursor = NSMaxRange(marker)
        }
        return markers
    }

    static func emphasized(_ spans: [LoomCoreTextBackend.Label.Span], font: LoomFont) -> [LoomCoreTextBackend.Label.Span] {
        let string = spans.map(\.text).joined() as NSString
        let markers = boldMarkers(spans)
        guard !markers.isEmpty else { return spans }
        let bold = stride(from: 0, to: markers.count - 1, by: 2).map {
            NSRange(location: NSMaxRange(markers[$0]), length: markers[$0 + 1].location - NSMaxRange(markers[$0]))
        }
        func covers(_ ranges: [NSRange], _ piece: NSRange) -> Bool {
            ranges.contains { $0.location <= piece.location && NSMaxRange(piece) <= NSMaxRange($0) }
        }
        var result: [LoomCoreTextBackend.Label.Span] = []
        var location = 0
        for span in spans {
            let end = location + (span.text as NSString).length
            var cuts: Set<Int> = [location, end]
            for range in markers + bold {
                for bound in [range.location, NSMaxRange(range)] where bound > location && bound < end { cuts.insert(bound) }
            }
            let points = cuts.sorted()
            for (lower, upper) in zip(points, points.dropFirst()) {
                let piece = NSRange(location: lower, length: upper - lower)
                guard !covers(markers, piece) else { continue }
                var part = span.replacingText(string.substring(with: piece))
                if covers(bold, piece) { part.font = font }
                result.append(part)
            }
            location = end
        }
        return result
    }
}
