import Foundation
import DocumentRecords

enum DocumentWireError: Error { case invalid }

struct DocumentWireReader {
    let data: Data
    var offset = 8

    mutating func integer() throws -> Int {
        Int(try word(4))
    }

    mutating func number() throws -> Double {
        Double(bitPattern: try word(8))
    }

    private mutating func word(_ width: Int) throws -> UInt64 {
        guard offset >= 0, data.count - offset >= width else { throw DocumentWireError.invalid }
        let start = offset
        offset += width
        var value: UInt64 = 0
        if #available(macOS 26.0, iOS 26.0, *) {
            let bytes = data.span
            for index in (start ..< start + width).reversed() {
                value = value << 8 | UInt64(bytes[index])
            }
        } else {
            let first = data.startIndex + start
            for index in (first ..< first + width).reversed() {
                value = value << 8 | UInt64(data[index])
            }
        }
        return value
    }

    mutating func content(limit: Int) throws -> Data {
        let count = try integer()
        guard count <= limit, count <= data.count - offset else { throw DocumentWireError.invalid }
        let start = data.startIndex + offset
        offset += count
        return data[start ..< start + count]
    }

    mutating func string(limit: Int) throws -> String {
        guard let value = String(data: try content(limit: limit), encoding: .utf8) else { throw DocumentWireError.invalid }
        return value
    }

    mutating func color() throws -> [Double] {
        try [number(), number(), number(), number()]
    }
}

struct DocumentWireWriter {
    var data: Data

    mutating func integer(_ value: Int) {
        data.append(contentsOf: [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
                                 UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    mutating func number(_ value: Double) {
        integer(Int(value.bitPattern & 0xffffffff))
        integer(Int(value.bitPattern >> 32))
    }

    mutating func content(_ value: Data) {
        integer(value.count)
        data.append(value)
    }

    mutating func string(_ value: String) {
        integer(value.utf8.count)
        data.append(contentsOf: value.utf8)
    }
}

enum DocumentTextWire {
    private static let magic = Data([68, 79, 67, 84, 69, 88, 84, 2])

    static func encode(_ value: DocumentAttributedText) -> Data? {
        guard value.isValid else { return nil }
        var size = 16 + value.text.utf8.count
        for run in value.runs {
            size += 12
            if let name = run.fontName { size += 4 + name.utf8.count }
            if run.fontSize != nil { size += 8 }
            if run.underline != nil { size += 4 }
            if run.strikethrough != nil { size += 4 }
            if run.foreground != nil { size += 32 }
            if run.background != nil { size += 32 }
            if let link = run.link { size += 4 + link.utf8.count }
            if run.alignment != nil { size += 4 }
            if let attachment = run.attachment {
                size += 8 + attachment.filename.utf8.count + attachment.data.count
                if let preview = attachment.preview { size += 28 + preview.data.count }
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
            var flags = 0
            if run.fontName != nil { flags |= 1 }
            if run.fontSize != nil { flags |= 2 }
            if run.bold { flags |= 4 }
            if run.italic { flags |= 8 }
            if run.underline != nil { flags |= 16 }
            if run.strikethrough != nil { flags |= 32 }
            if run.foreground != nil { flags |= 64 }
            if run.background != nil { flags |= 128 }
            if run.link != nil { flags |= 256 }
            if run.alignment != nil { flags |= 512 }
            if run.attachment != nil { flags |= 1024 }
            if run.attachment?.preview != nil { flags |= 2048 }
            writer.integer(flags)
            if let name = run.fontName { writer.string(name) }
            if let size = run.fontSize { writer.number(size) }
            if let underline = run.underline { writer.integer(underline) }
            if let strikethrough = run.strikethrough { writer.integer(strikethrough) }
            if let color = run.foreground { color.forEach { writer.number($0) } }
            if let color = run.background { color.forEach { writer.number($0) } }
            if let link = run.link { writer.string(link) }
            if let alignment = run.alignment { writer.integer(alignment) }
            if let attachment = run.attachment {
                writer.string(attachment.filename)
                writer.content(attachment.data)
                if let preview = attachment.preview {
                    writer.integer(preview.width)
                    writer.integer(preview.height)
                    writer.number(Double(preview.size.width))
                    writer.number(Double(preview.size.height))
                    writer.content(preview.data)
                }
            }
        }
        return writer.data
    }

    static func decode(_ data: Data) -> DocumentAttributedText? {
        guard data.count <= DocumentLimits.maximumReplyBytes, data.starts(with: magic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let text = try reader.string(limit: DocumentLimits.maximumTextUnits * 4)
            let count = try reader.integer()
            guard count <= DocumentLimits.maximumRuns, count <= (data.count - reader.offset) / 12 else { throw DocumentWireError.invalid }
            var runs: [DocumentTextRun] = []
            runs.reserveCapacity(count)
            var attachmentBytes = 0
            for _ in 0 ..< count {
                let location = try reader.integer()
                let length = try reader.integer()
                let flags = try reader.integer()
                guard flags <= 4095, flags & 2048 == 0 || flags & 1024 != 0 else { throw DocumentWireError.invalid }
                var run = DocumentTextRun(location: location, length: length, bold: flags & 4 != 0, italic: flags & 8 != 0)
                if flags & 1 != 0 { run.fontName = try reader.string(limit: 256) }
                if flags & 2 != 0 { run.fontSize = try reader.number() }
                if flags & 16 != 0 { run.underline = try reader.integer() }
                if flags & 32 != 0 { run.strikethrough = try reader.integer() }
                if flags & 64 != 0 { run.foreground = try reader.color() }
                if flags & 128 != 0 { run.background = try reader.color() }
                if flags & 256 != 0 { run.link = try reader.string(limit: 8192) }
                if flags & 512 != 0 { run.alignment = try reader.integer() }
                if flags & 1024 != 0 {
                    let filename = try reader.string(limit: 1024)
                    let content = try reader.content(limit: DocumentTextAttachment.maximumBytes - attachmentBytes)
                    attachmentBytes += content.count
                    var preview: DocumentImagePreview?
                    if flags & 2048 != 0 {
                        let width = try reader.integer()
                        let height = try reader.integer()
                        let size = try CGSize(width: reader.number(), height: reader.number())
                        let pixels = try reader.content(limit: DocumentTextAttachment.maximumBytes - attachmentBytes)
                        attachmentBytes += pixels.count
                        preview = DocumentImagePreview(data: pixels, width: width, height: height, size: size)
                    }
                    run.attachment = DocumentTextAttachment(data: content, filename: filename, preview: preview)
                }
                runs.append(run)
            }
            let value = DocumentAttributedText(text: text, runs: runs)
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        } catch { return nil }
    }
}
