import Foundation
import TelegramRust

public enum PlatformPhotoJPEG {
    public enum Layout {
        case bgrx
        case premultipliedRGBA
    }

    public static func fits(width: Int, height: Int) -> Bool {
        var input = [UInt8]()
        input.reserveCapacity(16)
        PlatformJPEG.appendU64(&input, UInt64(bitPattern: Int64(width)))
        PlatformJPEG.appendU64(&input, UInt64(bitPattern: Int64(height)))
        var none: [UInt8] = []
        return telegram_jpeg_photo_fits(0, input, input.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    public static func encode(width: Int, height: Int, quality: Float, layout: Layout, rows: (Range<Int>) -> [UInt8]) -> Data? {
        guard fits(width: width, height: height), quality.isFinite else { return nil }
        var header = [UInt8]()
        header.reserveCapacity(24)
        PlatformJPEG.appendU64(&header, UInt64(bitPattern: Int64(width)))
        PlatformJPEG.appendU64(&header, UInt64(bitPattern: Int64(height)))
        PlatformJPEG.appendU32(&header, quality.bitPattern)
        PlatformJPEG.appendU32(&header, layout == .bgrx ? 0 : 1)
        guard let session = telegram_jpeg_photo_start(0, header, header.count).object else { return nil }
        defer { _ = loom_bridge_free(session) }
        var none: [UInt8] = []
        for top in stride(from: 0, to: height, by: 16) {
            let lines = top ..< min(top + 16, height)
            let bytes = rows(lines)
            guard bytes.count == lines.count * width * 4,
                  telegram_jpeg_photo_add(session, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE else { return nil }
        }
        return telegram_jpeg_photo_finish(session, [], 0).bytes.map(Data.init)
    }
}

struct PhotoJPEGPlane {
    let columns: Int
    let rows: Int

    init(columns: Int, rows: Int, table: [UInt8]) {
        self.columns = columns
        self.rows = rows
    }
}

struct PhotoJPEGScan {
    struct Table {
        let definition: [UInt8]
        let payload: [UInt8]
    }

    private var blocks = 0
    private var isRefinement = false
    private var first = 1
    private var last = 63
    private var shift = 0

    static func buffer(columns: Int) -> [UInt32] { [] }

    mutating func addCoefficients(of plane: PhotoJPEGPlane, from first: Int, through last: Int, shift: Int, buffer: inout [UInt32]) {
        (blocks, isRefinement, self.first, self.last, self.shift) = (plane.columns * plane.rows, false, first, last, shift)
    }

    mutating func refineCoefficients(of plane: PhotoJPEGPlane, from first: Int, through last: Int, shift: Int, buffer: inout [UInt32]) {
        (blocks, isRefinement, self.first, self.last, self.shift) = (plane.columns * plane.rows, true, first, last, shift)
    }

    mutating func flushRun() {}

    func table(_ source: Int, id: UInt8) -> Table {
        var input = [UInt8]()
        input.reserveCapacity(24)
        for value in [UInt32(blocks), isRefinement ? 1 : 0, UInt32(first), UInt32(last), UInt32(shift), UInt32(id)] {
            PlatformJPEG.appendU32(&input, value)
        }
        guard let raw = telegram_jpeg_empty_scan(0, input, input.count).bytes, raw.count >= 4 else {
            return Table(definition: [], payload: [])
        }
        let defLen = Int(UInt32(raw[0]) | UInt32(raw[1]) << 8 | UInt32(raw[2]) << 16 | UInt32(raw[3]) << 24)
        guard 4 + defLen <= raw.count else { return Table(definition: [], payload: []) }
        return Table(definition: Array(raw[4 ..< 4 + defLen]), payload: Array(raw[(4 + defLen)...]))
    }

    static func table(_ counts: [Int], id: UInt8) -> Table {
        var input = [UInt8]()
        input.reserveCapacity(counts.count * 8)
        for count in counts { PlatformJPEG.appendU64(&input, UInt64(max(0, count))) }
        let definition = telegram_jpeg_huffman(UInt64(id), input, input.count).bytes ?? []
        return Table(definition: definition, payload: [])
    }

    mutating func write(_ tables: [Table], to file: inout Data) {
        if let first = tables.first { file.append(contentsOf: first.payload) }
    }
}

private final class JPEGWriterHandle {
    let id: UInt64

    init(_ id: UInt64) { self.id = id }

    deinit { _ = loom_bridge_free(id) }
}

struct JPEGScanWriter {
    private let handle: JPEGWriterHandle?

    init(capacity: Int) {
        handle = telegram_jpeg_writer_open(UInt64(max(0, capacity)), [], 0).object.map(JPEGWriterHandle.init)
    }

    @discardableResult
    mutating func put(_ code: UInt32, bits: UInt32, length: UInt64) -> Bool {
        guard let id = handle?.id else { return false }
        var input = [UInt8]()
        input.reserveCapacity(12)
        PlatformJPEG.appendU32(&input, code)
        PlatformJPEG.appendU32(&input, bits)
        PlatformJPEG.appendU32(&input, UInt32(truncatingIfNeeded: length))
        var full: [UInt8] = [0]
        guard telegram_jpeg_writer_put(id, input, input.count, &full, 1) == TELEGRAM_RUST_DONE else { return false }
        return full[0] != 0
    }

    mutating func move(to file: inout Data) {
        take(mode: 0, to: &file)
    }

    mutating func finish(to file: inout Data) {
        take(mode: 1, to: &file)
    }

    private func take(mode: UInt64, to file: inout Data) {
        guard let id = handle?.id else { return }
        var input = [UInt8]()
        PlatformJPEG.appendU64(&input, id)
        if let drained = telegram_jpeg_writer_take(mode, input, input.count).bytes {
            file.append(contentsOf: drained)
        }
    }
}
