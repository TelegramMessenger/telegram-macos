import Foundation
import DocumentMessages
import DocumentRecords

@available(macOS 12.0, *)
enum DocumentMarkdownWire {
    private static let magic = Data([68, 79, 67, 77, 65, 82, 75, 1])

    static func encode(_ value: DocumentMarkdownText) -> Data? {
        guard value.isValid else { return nil }
        var size = 16 + value.text.utf8.count
        for run in value.runs {
            size += 16
            for string in [run.link, run.image, run.alternate] {
                if let string { size += 4 + string.utf8.count }
            }
            for component in run.components {
                size += 20 + component.columns.count * 4
                if let hint = component.hint { size += 4 + hint.utf8.count }
            }
        }
        guard size <= DocumentLimits.maximumReplyBytes else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: size))
        writer.data.append(magic)
        writer.string(value.text)
        writer.integer(value.runs.count)
        for run in value.runs {
            writer.integer(run.location)
            writer.integer(run.length)
            let flags = Int(run.inline) << 3 | (run.link == nil ? 0 : 1) | (run.image == nil ? 0 : 2) | (run.alternate == nil ? 0 : 4)
            writer.integer(flags)
            for string in [run.link, run.image, run.alternate] {
                if let string { writer.string(string) }
            }
            writer.integer(run.components.count)
            for component in run.components {
                writer.integer(component.identity)
                writer.integer(component.kind)
                writer.integer(component.value)
                writer.integer(component.hint == nil ? 0 : 1)
                if let hint = component.hint { writer.string(hint) }
                writer.integer(component.columns.count)
                for column in component.columns { writer.integer(column) }
            }
        }
        return writer.data
    }

    static func decode(_ data: Data) -> DocumentMarkdownText? {
        guard data.count <= DocumentLimits.maximumReplyBytes, data.starts(with: magic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let text = try reader.string(limit: 1_600_000)
            let count = try reader.integer()
            guard count <= 20_000, count <= (data.count - reader.offset) / 16 else { throw DocumentWireError.invalid }
            var runs: [DocumentMarkdownText.Run] = []
            runs.reserveCapacity(count)
            var stringBytes = 0
            for _ in 0 ..< count {
                let location = try reader.integer()
                let length = try reader.integer()
                let flags = try reader.integer()
                guard flags <= 4095 else { throw DocumentWireError.invalid }
                var strings: [String?] = []
                for flag in [1, 2, 4] {
                    if flags & flag != 0 {
                        let string = try reader.string(limit: min(2_097_152, 16_777_216 - stringBytes))
                        stringBytes += string.utf8.count
                        strings.append(string)
                    } else { strings.append(nil) }
                }
                let componentCount = try reader.integer()
                guard componentCount <= 128, componentCount <= (data.count - reader.offset) / 20 else { throw DocumentWireError.invalid }
                var components: [DocumentMarkdownText.Component] = []
                components.reserveCapacity(componentCount)
                for _ in 0 ..< componentCount {
                    let identity = try reader.integer()
                    let kind = try reader.integer()
                    let value = try reader.integer()
                    let hasHint = try reader.integer()
                    guard hasHint <= 1 else { throw DocumentWireError.invalid }
                    let hint = hasHint == 1 ? try reader.string(limit: 32768) : nil
                    let columnCount = try reader.integer()
                    guard columnCount <= 32, columnCount <= (data.count - reader.offset) / 4 else { throw DocumentWireError.invalid }
                    var columns: [Int] = []
                    for _ in 0 ..< columnCount { columns.append(try reader.integer()) }
                    components.append(.init(identity: identity, kind: kind, value: value, hint: hint, columns: columns))
                }
                runs.append(.init(location: location, length: length, components: components, inline: UInt(flags >> 3), link: strings[0], image: strings[1], alternate: strings[2]))
            }
            let result = DocumentMarkdownText(text: text, runs: runs)
            guard reader.offset == data.count, result.isValid else { throw DocumentWireError.invalid }
            return result
        } catch { return nil }
    }
}
