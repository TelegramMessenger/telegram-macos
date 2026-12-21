import Foundation
import LoomCore

public struct LoomInlinePreview {
    public private(set) var string = ""
    public private(set) var runs: [LoomRun] = []
    private var length = 0

    public init() {}

    public mutating func append(_ text: String, color: ColorRef? = nil, emoji: String? = nil, weight: String? = nil) {
        guard !text.isEmpty, runs.count < LoomSpans.maxSpans else { return }
        var run = LoomRun(location: length, length: text.utf16.count)
        run.color = color
        run.emoji = emoji
        if let weight { run.weight = weight }
        runs.append(run)
        string += text
        length += run.length
    }

    public mutating func append(_ spans: LoomParsedSpans, emojiPrefix: String? = nil) {
        let rich = spans.rich
        let sourceRuns = rich.runs.prefix(LoomSpans.maxSpans - runs.count)
        guard !sourceRuns.isEmpty else { return }
        let size = rich.string.utf16.count
        var consumed = 0
        var contiguous = true
        for var run in sourceRuns {
            guard run.location >= 0, run.length >= 0, run.location <= size - run.length else { continue }
            contiguous = contiguous && run.location == consumed
            run.location = length + consumed
            if let emojiPrefix, let id = run.emoji { run.emoji = emojiPrefix + id }
            runs.append(run)
            consumed += run.length
        }
        if contiguous && consumed == size {
            string += rich.string
        } else {
            let text = rich.string as NSString
            for run in sourceRuns where run.location >= 0 && run.length >= 0 && run.location <= size - run.length {
                string += text.substring(with: run.range)
            }
        }
        length += consumed
    }

    public func value(selected: Bool = false) -> Value {
        guard !runs.isEmpty else { return .spans(.empty) }
        var styled = runs
        if selected {
            for index in styled.indices { styled[index].color = nil }
        }
        return .spans(LoomParsedSpans(LoomRichText(string: string, runs: styled)))
    }

    @inlinable public static func line<Entities: Collection>(_ text: String, entities: Entities,
        media: (Entities.Element) -> (Range<Int>, Int64)?) -> Value? {
        let length = text.utf16.count
        guard !entities.isEmpty, entities.count < LoomSpans.maxSpans / 2 else { return nil }
        var runs: [LoomRun] = []
        runs.reserveCapacity(entities.count * 2 + 1)
        var cursor = 0
        for entity in entities {
            guard let (range, id) = media(entity), range.lowerBound >= cursor, range.upperBound <= length, range.count >= 2,
                  let indices = Range(NSRange(location: range.lowerBound, length: range.count), in: text),
                  text[indices].utf16.count == range.count, text[indices].count == 1 else { return nil }
            if cursor < range.lowerBound { runs.append(LoomRun(location: cursor, length: range.lowerBound - cursor)) }
            var run = LoomRun(location: range.lowerBound, length: range.count)
            run.emoji = String(id)
            runs.append(run)
            cursor = range.upperBound
        }
        if cursor < length { runs.append(LoomRun(location: cursor, length: length - cursor)) }
        return .spans(LoomParsedSpans(LoomRichText(string: text, runs: runs)))
    }
}

public struct LoomPreviewMetrics {
    private struct Key: Hashable {
        let bytes: [UInt8]
        let width: CGFloat?
    }
    private var frames: [Key: CGRect] = [:]
    private var font: FontSpec?
    private var revision = 0

    public init() {}

    public mutating func frame(_ text: String, font: FontSpec, revision: Int, width: CGFloat? = nil, measure: () -> CGRect) -> CGRect {
        guard text.utf8.count <= 256 else { return measure() }
        if self.revision != revision || self.font != font {
            self.revision = revision
            self.font = font
            frames.removeAll(keepingCapacity: true)
        }
        let key = Key(bytes: Array(text.utf8), width: width)
        if let cached = frames[key] { return cached }
        let result = measure()
        if frames.count < 128 { frames[key] = result }
        return result
    }
}

public final class LoomPreviewMedia<Media> {
    private var generation = 0
    private var entries: [String: (item: Media, generation: Int)] = [:]

    public init() {}

    public func register(_ item: Media, id: String) {
        generation += 1
        entries[id] = (item, generation)
        if entries.count > 513 {
            let cutoff = generation - 128
            entries = entries.filter { $0.value.generation > cutoff }
        }
    }

    public subscript(id: String) -> Media? {
        entries[id]?.item
    }
}
