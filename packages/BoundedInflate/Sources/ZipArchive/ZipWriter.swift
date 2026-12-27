import Foundation
import TelegramRust

final class ZipWriter {
    private static let inputSize = 65536, cancelInterval: UInt64 = 1 << 20

    private let path: String
    private var handle: UInt64?
    private var input = [UInt8](repeating: 0, count: ZipWriter.inputSize)

    init(_ path: String) throws {
        self.path = path
        let pathBytes = Array(path.utf8)
        let answer = telegram_zip_writer_create(1, pathBytes, pathBytes.count)
        guard answer.state == TELEGRAM_RUST_DONE else { throw ZipError.zipFail }
        handle = answer.id
    }

    deinit {
        closeOutput()
    }

    func add(_ file: ZipFile, name: String, modified: Date?, isCancelled: () -> Bool) throws -> Bool {
        guard let id = handle else { throw ZipError.zipFail }
        let nameBytes = Array(name.utf8)
        let time = Self.dosTime(modified)
        var header: [UInt8] = [
            UInt8(truncatingIfNeeded: time), UInt8(truncatingIfNeeded: time >> 8),
            UInt8(truncatingIfNeeded: time >> 16), UInt8(truncatingIfNeeded: time >> 24),
        ]
        header.append(contentsOf: nameBytes)
        var status: [UInt8] = [0]
        try check(telegram_zip_writer_begin(id, header, header.count, &status, 1), status[0])
        var original: UInt64 = 0
        while true {
            let count = try file.read(&input)
            guard count > 0 else { return true }
            let checked = original / Self.cancelInterval
            original += UInt64(count)
            guard original < UInt64(UInt32.max) else { throw ZipError.sizeLimit }
            try check(telegram_zip_writer_write(id, input, count, &status, 1), status[0])
            if original / Self.cancelInterval != checked, isCancelled() { return false }
        }
    }

    func finish() throws {
        guard let id = handle else { return }
        var status: [UInt8] = [0]
        let call = telegram_zip_writer_finish(id, [], 0, &status, 1)
        closeOutput()
        try check(call, status[0])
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

    private func check(_ call: UInt32, _ code: UInt8) throws {
        guard call == TELEGRAM_RUST_DONE else { throw ZipError.zipFail }
        if code == 1 { throw ZipError.sizeLimit }
        if code != 0 { throw ZipError.zipFail }
    }

    private func closeOutput() {
        if let id = handle {
            handle = nil
            _ = loom_bridge_free(id)
        }
    }
}
