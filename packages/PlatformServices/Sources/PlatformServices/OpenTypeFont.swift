import Foundation
import PathRaster
import TelegramRust

final class OpenTypeHandle {
    let id: UInt64

    init(_ id: UInt64) { self.id = id }

    deinit { _ = loom_bridge_free(id) }
}

enum OpenTypeCodec {
    static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }

    static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)]
    }

    static func u64(_ value: UInt64) -> [UInt8] {
        [
            UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24),
            UInt8(truncatingIfNeeded: value >> 32), UInt8(truncatingIfNeeded: value >> 40),
            UInt8(truncatingIfNeeded: value >> 48), UInt8(truncatingIfNeeded: value >> 56),
        ]
    }

    static func readU16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
    }

    static func readU32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }

    static func readU64(_ bytes: [UInt8], _ at: Int) -> UInt64 {
        UInt64(readU32(bytes, at)) | UInt64(readU32(bytes, at + 4)) << 32
    }

    static func readF32(_ bytes: [UInt8], _ at: Int) -> Float {
        Float(bitPattern: readU32(bytes, at))
    }

    static func readF64(_ bytes: [UInt8], _ at: Int) -> Double {
        Double(bitPattern: readU64(bytes, at))
    }

    static func readStrings(_ bytes: [UInt8], _ at: inout Int) -> [String] {
        guard at + 4 <= bytes.count else { return [] }
        let count = Int(readU32(bytes, at))
        at += 4
        var result: [String] = []
        result.reserveCapacity(min(count, 64))
        for _ in 0..<count {
            guard at + 4 <= bytes.count else { break }
            let length = Int(readU32(bytes, at))
            at += 4
            guard at + length <= bytes.count else { break }
            result.append(String(decoding: bytes[at..<at + length], as: UTF8.self))
            at += length
        }
        return result
    }
}

public struct OpenTypeFace {
    public typealias Reader = (_ offset: Int, _ count: Int) -> [UInt8]?

    private static let maximumTableBytes = 1 << 22, maximumFaces = 64, maximumTables = 256, maximumReadBytes = 1 << 24, maximumLargeTableBytes = 1 << 26
    private let read: Reader
    private let tables: [String: (offset: Int, count: Int)]

    public static func faces(_ read: @escaping Reader) -> [OpenTypeFace] {
        guard let start = read(0, 12).map(FontBytes.init) else { return [] }
        guard start.uint(0, 4) == 0x7474_6366 else { return [OpenTypeFace(read, at: 0)].compactMap { $0 } }
        guard let count = start.uint(8, 4), count <= maximumFaces, let offsets = read(12, count * 4).map(FontBytes.init) else { return [] }
        return (0..<count).compactMap { offsets.uint($0 * 4, 4).flatMap { OpenTypeFace(read, at: $0) } }
    }

    private init?(_ read: @escaping Reader, at start: Int) {
        guard let count = read(start, 12).flatMap({ FontBytes($0).uint(4, 2) }), count <= Self.maximumTables, let records = read(start + 12, count * 16).map(FontBytes.init) else { return nil }
        var tables: [String: (offset: Int, count: Int)] = [:]
        for at in stride(from: 0, to: count * 16, by: 16) {
            guard let offset = records.uint(at + 8, 4), let count = records.uint(at + 12, 4) else { return nil }
            tables[String(decoding: records.bytes[at..<at + 4], as: UTF8.self)] = (offset, count)
        }
        (self.read, self.tables) = (read, tables)
    }

    func has(_ tag: String) -> Bool { tables[tag] != nil }

    func bytes(of tag: String, at start: Int, count: Int) -> [UInt8]? {
        guard let (offset, length) = tables[tag], start >= 0, count > 0, count <= Self.maximumReadBytes, start <= length - count else { return nil }
        return read(offset + start, count)
    }

    func table(_ tag: String) -> FontBytes? {
        guard let (offset, count) = tables[tag], (1...Self.maximumTableBytes).contains(count) else { return nil }
        return read(offset, count).map(FontBytes.init)
    }

    func part(_ tag: String, at start: Int, count: Int) -> FontBytes? {
        guard let table = tables[tag], start >= 0, count > 0, start <= table.count - count else { return nil }
        return read(table.offset + start, count).map(FontBytes.init)
    }

    func pack(_ tags: [String], large: String? = nil) -> [UInt8] {
        var parts: [([UInt8], [UInt8])] = []
        for tag in tags {
            guard let data = table(tag)?.bytes, !data.isEmpty else { continue }
            parts.append((Array(tag.utf8), Array(data)))
        }
        if let large, let (offset, count) = tables[large], (1...Self.maximumLargeTableBytes).contains(count), let data = read(offset, count), !data.isEmpty {
            parts.append((Array(large.utf8), data))
        }
        var header: [UInt8] = [0, 1, 0, 0, UInt8(parts.count >> 8), UInt8(parts.count & 0xFF), 0, 0, 0, 0, 0, 0]
        var offset = 12 + parts.count * 16
        var body: [UInt8] = []
        body.reserveCapacity(parts.reduce(0) { $0 + $1.1.count })
        for (tag, data) in parts {
            header += tag + [0, 0, 0, 0]
            header += [UInt8((offset >> 24) & 0xFF), UInt8((offset >> 16) & 0xFF), UInt8((offset >> 8) & 0xFF), UInt8(offset & 0xFF)]
            let length = data.count
            header += [UInt8((length >> 24) & 0xFF), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)]
            body += data
            offset += length
        }
        return header + body
    }

    public var names: (family: [String], style: [String], postScript: [String]) {
        guard let file = table("name") else { return ([], [], []) }
        let input = Array(file.bytes)
        guard let output = telegram_open_type_names(0, input, input.count).bytes else { return ([], [], []) }
        var at = 0
        return (OpenTypeCodec.readStrings(output, &at), OpenTypeCodec.readStrings(output, &at), OpenTypeCodec.readStrings(output, &at))
    }
}

public struct OpenTypeFont {
    public let glyphNames: [String]
    private let handle: OpenTypeHandle

    public init?(_ face: OpenTypeFace) {
        let bytes = face.pack(["head", "maxp", "hhea", "hmtx", "cmap", "GSUB", "GPOS"])
        let answer = telegram_open_type_font_create(0, bytes, bytes.count)
        guard answer.state == TELEGRAM_RUST_DONE else { return nil }
        let handle = OpenTypeHandle(answer.id)
        var names: [String] = []
        if let raw = telegram_open_type_font_names(handle.id, [], 0).bytes, raw.count >= 8 {
            let total = Int(OpenTypeCodec.readU32(raw, 0))
            let count = Int(OpenTypeCodec.readU32(raw, 4))
            names = [String](repeating: "", count: total)
            var at = 8
            for _ in 0..<count {
                guard at + 4 <= raw.count else { break }
                let index = Int(OpenTypeCodec.readU16(raw, at))
                let length = Int(OpenTypeCodec.readU16(raw, at + 2))
                at += 4
                guard at + length <= raw.count else { break }
                if index < names.count { names[index] = String(decoding: raw[at..<at + length], as: UTF8.self) }
                at += length
            }
        }
        (self.handle, self.glyphNames) = (handle, names)
    }

    func glyph(of scalar: Unicode.Scalar) -> UInt16? {
        let input = OpenTypeCodec.u32(scalar.value)
        var out = [UInt8](repeating: 0, count: 2)
        guard telegram_open_type_font_glyph(handle.id, input, 4, &out, 2) == TELEGRAM_RUST_DONE else { return nil }
        return OpenTypeCodec.readU16(out, 0)
    }

    static func coverage(of face: OpenTypeFace) -> [UInt32: UInt16] {
        let bytes = face.pack(["maxp", "cmap"])
        guard let raw = telegram_open_type_font_coverage(0, bytes, bytes.count).bytes else { return [:] }
        var map: [UInt32: UInt16] = [:]
        map.reserveCapacity(raw.count / 6)
        var at = 0
        while at + 6 <= raw.count {
            map[OpenTypeCodec.readU32(raw, at)] = OpenTypeCodec.readU16(raw, at + 4)
            at += 6
        }
        return map
    }

    func advance(of glyph: UInt16) -> CGFloat {
        let input = OpenTypeCodec.u16(glyph)
        var out = [UInt8](repeating: 0, count: 8)
        guard telegram_open_type_font_advance(handle.id, input, 2, &out, 8) == TELEGRAM_RUST_DONE else { return 0 }
        return CGFloat(OpenTypeCodec.readF64(out, 0))
    }

    public func shape(_ character: Character) -> (glyphs: [UInt16], width: CGFloat)? {
        let utf8 = character.utf8
        let count = utf8.count
        if count <= 4 {
            var input: [UInt8] = [0, 0, 0, 0]
            var i = 0
            for byte in utf8 { input[i] = byte; i += 1 }
            var out: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            guard telegram_open_type_font_shape(handle.id, input, count, &out, 20) == TELEGRAM_RUST_DONE else { return nil }
            let width = CGFloat(OpenTypeCodec.readF64(out, 0))
            let glyphCount = Int(OpenTypeCodec.readU32(out, 8))
            guard glyphCount <= 4 else { return nil }
            if glyphCount == 1 { return ([OpenTypeCodec.readU16(out, 12)], width) }
            if glyphCount == 0 { return ([], width) }
            var glyphs: [UInt16] = []
            glyphs.reserveCapacity(glyphCount)
            for index in 0..<glyphCount { glyphs.append(OpenTypeCodec.readU16(out, 12 + index * 2)) }
            return (glyphs, width)
        }
        let input = Array(utf8)
        let capacity = 12 + count * 2
        var out = [UInt8](repeating: 0, count: capacity)
        guard telegram_open_type_font_shape(handle.id, input, count, &out, capacity) == TELEGRAM_RUST_DONE else { return nil }
        let width = CGFloat(OpenTypeCodec.readF64(out, 0))
        let glyphCount = Int(OpenTypeCodec.readU32(out, 8))
        guard 12 + glyphCount * 2 <= capacity else { return nil }
        if glyphCount == 1 { return ([OpenTypeCodec.readU16(out, 12)], width) }
        var glyphs: [UInt16] = []
        glyphs.reserveCapacity(glyphCount)
        for index in 0..<glyphCount { glyphs.append(OpenTypeCodec.readU16(out, 12 + index * 2)) }
        return (glyphs, width)
    }
}
