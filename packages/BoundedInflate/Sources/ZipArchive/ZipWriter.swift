import Foundation
import ZipDeflate

final class ZipWriter {
    private static let inputSize = 16384, outputSize = 65536, cancelInterval: UInt64 = 1 << 20

    private let path: String
    private var output: Int32
    private var position: UInt64 = 0
    private var entries = 0
    private var directory = ZipBytes()
    private var input = [UInt8](repeating: 0, count: ZipWriter.inputSize)
    private var compressed = [UInt8](repeating: 0, count: ZipWriter.outputSize)

    init(_ path: String) throws {
        self.path = path
        output = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        guard output >= 0 else { throw ZipError.zipFail }
    }

    deinit {
        closeOutput()
    }

    func add(_ file: Int32, name: String, modified: Date?, isCancelled: () -> Bool) throws -> Bool {
        let name = Array(name.utf8), header = position
        guard name.count <= 0xffff, header < UInt64(UInt32.max) else { throw ZipError.sizeLimit }
        let flags: UInt16 = name.contains { $0 >= 0x80 } ? 0x802 : 2, time = Self.dosTime(modified)
        var local = ZipBytes()
        local.append(0x0403_4b50 as UInt32)
        local.append(20 as UInt16, flags, 8)
        local.append(time, 0, 0, 0)
        local.append(UInt16(name.count), 0)
        local.bytes += name
        try write(local.bytes, count: local.bytes.count)

        guard let sizes = try compress(file, isCancelled: isCancelled) else { return false }
        guard sizes.compressed < UInt64(UInt32.max) else { throw ZipError.sizeLimit }
        var fields = ZipBytes()
        fields.append(sizes.crc, UInt32(sizes.compressed), UInt32(sizes.original))
        guard pwrite(output, fields.bytes, fields.bytes.count, off_t(header + 14)) == fields.bytes.count else { throw ZipError.zipFail }

        directory.append(0x0201_4b50 as UInt32)
        directory.append(0 as UInt16, 20, flags, 8)
        directory.append(time, sizes.crc, UInt32(sizes.compressed), UInt32(sizes.original))
        directory.append(UInt16(name.count), 0, 0, 0, sizes.isText ? 1 : 0)
        directory.append(0 as UInt32, UInt32(header))
        directory.bytes += name
        entries += 1
        return true
    }

    func finish() throws {
        guard output >= 0 else { return }
        let start = position, size = UInt64(directory.bytes.count)
        guard start < UInt64(UInt32.max), size < UInt64(UInt32.max) else { throw ZipError.sizeLimit }
        try write(directory.bytes, count: directory.bytes.count)
        var end = ZipBytes()
        if entries >= 0xffff {
            let count = UInt64(entries)
            end.append(0x0606_4b50 as UInt32)
            end.append(44 as UInt64)
            end.append(45 as UInt16, 45)
            end.append(0 as UInt32, 0)
            end.append(count, count, size, start)
            end.append(0x0706_4b50 as UInt32, 0)
            end.append(start + size)
            end.append(1 as UInt32)
        }
        let count = UInt16(clamping: entries)
        end.append(0x0605_4b50 as UInt32)
        end.append(0 as UInt16, 0, count, count)
        end.append(UInt32(size), UInt32(start))
        end.append(0 as UInt16)
        try write(end.bytes, count: end.bytes.count)
        guard closeOutput() else { throw ZipError.zipFail }
    }

    func discard() {
        closeOutput()
        try? FileManager.default.removeItem(atPath: path)
    }

    static func dosTime(_ date: Date?) -> UInt32 {
        guard let date else { return 0x0020_0000 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 0
        guard year >= 1980 else { return 0x0021_0000 }
        guard year <= 2107 else { return 0xff9f_bf7d }
        let day: Int = parts.day ?? 0, month: Int = parts.month ?? 1
        let hour: Int = parts.hour ?? 0, minute: Int = parts.minute ?? 0, second: Int = parts.second ?? 0
        let packedDate = day + 32 * month + 512 * (year - 1980)
        let packedTime = second / 2 + 32 * minute + 2048 * hour
        return UInt32(clamping: packedDate << 16 | packedTime)
    }

    private func compress(_ file: Int32, isCancelled: () -> Bool) throws -> (crc: UInt32, compressed: UInt64, original: UInt64, isText: Bool)? {
        guard let deflater = telegram_zip_deflater_create() else { throw ZipError.zipFail }
        defer { telegram_zip_deflater_free(deflater) }
        let start = position
        var original: UInt64 = 0, written = 0
        while true {
            let count = try read(file)
            var consumed = 0, result = telegram_zip_deflate_more
            repeat {
                if written == Self.outputSize {
                    try write(compressed, count: written)
                    written = 0
                }
                guard consumed < count || count == 0 else { break }
                result = telegram_zip_deflater_run(deflater, input, count, &consumed, &compressed, Self.outputSize, &written, count == 0 ? 1 : 0)
                guard result != telegram_zip_deflate_failed else { throw ZipError.zipFail }
            } while result != telegram_zip_deflate_finished
            guard result != telegram_zip_deflate_finished else { break }
            let checked = original / Self.cancelInterval
            original += UInt64(count)
            guard original < UInt64(UInt32.max) else { throw ZipError.sizeLimit }
            if original / Self.cancelInterval != checked, isCancelled() { return nil }
        }
        try write(compressed, count: written)
        return (telegram_zip_deflater_crc(deflater), position - start, original, telegram_zip_deflater_is_text(deflater) != 0)
    }

    private func read(_ file: Int32) throws -> Int {
        while true {
            let count = Foundation.read(file, &input, Self.inputSize)
            if count >= 0 { return count }
            guard errno == EINTR else { throw ZipError.zipFail }
        }
    }

    private func write(_ bytes: [UInt8], count: Int) throws {
        var bytes = bytes, left = count
        while left > 0 {
            let written = Foundation.write(output, bytes, left)
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { throw ZipError.zipFail }
            left -= written
            position += UInt64(written)
            if left > 0 { bytes.removeFirst(written) }
        }
    }

    @discardableResult
    private func closeOutput() -> Bool {
        guard output >= 0 else { return true }
        defer { output = -1 }
        return close(output) == 0
    }
}

struct ZipBytes {
    var bytes: [UInt8] = []

    mutating func append<Value: FixedWidthInteger>(_ values: Value...) {
        for value in values {
            for shift in stride(from: 0, to: Value.bitWidth, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
    }
}
