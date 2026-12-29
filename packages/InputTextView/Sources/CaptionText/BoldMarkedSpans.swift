import Foundation
import LoomCore
import LoomUI
import TelegramRust

public extension LoomCaptionSpans {
    static func emphasized(_ caption: LoomCaptionSpans, font: LoomFont) -> LoomCaptionSpans {
        emphasize(caption.spans, formats: caption.formats, font: font)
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
        emphasize(spans, formats: [], font: font).spans
    }

    private static func emphasize(_ spans: [LoomCoreTextBackend.Label.Span], formats: [(range: NSRange, format: LoomCaptionSpans.Format)], font: LoomFont) -> LoomCaptionSpans {
        let string = spans.map(\.text).joined() as NSString
        let markers = boldMarkers(string)
        guard !markers.isEmpty else {
            return .init(spans: spans, formats: formats.filter { $0.range.length > 0 })
        }
        var input: [Int64] = [Int64(spans.count), Int64(markers.count), Int64(formats.count)]
        input += spans.map { Int64(($0.text as NSString).length) }
        for marker in markers { input += [Int64(marker.location), Int64(NSMaxRange(marker))] }
        for format in formats { input += [Int64(format.range.location), Int64(NSMaxRange(format.range))] }
        var output = [Int64](repeating: 0, count: 2 + 4 * (spans.count + markers.count + 1) + 3 * formats.count)
        let status = telegram_caption_bold_plan(0, input, input.count * 8, &output, output.count * 8)
        precondition(status == TELEGRAM_RUST_DONE)
        var at = 2
        let pieces = (0..<Int(output[0])).map { _ -> LoomCoreTextBackend.Label.Span in
            defer { at += 4 }
            let source = Int(output[at]), lower = Int(output[at + 1]), upper = Int(output[at + 2])
            var part = spans[source].replacingText(string.substring(with: NSRange(location: lower, length: upper - lower)))
            if output[at + 3] != 0 { part.font = font }
            return part
        }
        let mapped = (0..<Int(output[1])).map { _ -> (range: NSRange, format: LoomCaptionSpans.Format) in
            defer { at += 3 }
            let lower = Int(output[at + 1]), upper = Int(output[at + 2])
            return (NSRange(location: lower, length: upper - lower), formats[Int(output[at])].format)
        }
        return .init(spans: pieces, formats: mapped)
    }
}
