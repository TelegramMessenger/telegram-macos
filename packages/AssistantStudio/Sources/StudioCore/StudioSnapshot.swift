import Foundation
import PlatformServices
import TelegramRust

package enum StudioSnapshot {
    package static let maximumBytes = DraftStore.maxTotalBytes + (64 << 10)

    package static func checkFolder(_ url: URL) throws {
        do {
            _ = try Platform.current.regularFiles.openFolder(url.path)
        } catch let error as POSIXError where error.code == .ENOENT {
            return
        } catch {
            throw StudioError.denied("Invalid studio storage folder")
        }
    }

    package static func readRegularBytes(_ url: URL, minimum: Int = 0, maximum: Int) throws -> Data? {
        let file: PlatformOpenFile
        do {
            file = try Platform.current.regularFiles.openFile(url.path)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        } catch {
            throw StudioError.denied("Invalid studio storage file")
        }
        guard file.kind == .file, (minimum...maximum).contains(file.size) else {
            throw StudioError.denied("Invalid studio storage file")
        }
        let data = try file.read(upTo: maximum + 1)
        guard data.count == file.size else { throw StudioError.denied("Studio storage file changed while reading") }
        return data
    }

    package static func write(_ files: [String: Data], to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try DraftStore.writeAtomically(try encoder.encode(files), to: url)
    }

    package static func writeJSON<T: Encodable>(_ value: T, to url: URL, limit: Int? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        if let limit, data.count > limit { throw StudioError.budget("Studio index exceeds its size limit") }
        try DraftStore.writeAtomically(data, to: url)
    }

    package static func read(_ url: URL) -> [String: Data]? {
        guard let bytes = (try? readRegularBytes(url, maximum: maximumBytes)) ?? nil else { return nil }
        return decode(bytes)
    }

    package static func decode(_ bytes: Data) -> [String: Data]? {
        guard (41...maximumBytes).contains(bytes.count) else { return nil }
        let raw = Array(bytes)
        var out = [UInt8](repeating: 0, count: 5 + DraftStore.maxFiles * 16)
        guard telegram_studio_snapshot_decode(0, raw, raw.count, &out, out.count) == TELEGRAM_RUST_DONE, out[0] == 1 else {
            return nil
        }
        let count = readUInt32(out, at: 1)
        let base = bytes.startIndex
        var files: [String: Data] = [:]
        files.reserveCapacity(count)
        for index in 0 ..< count {
            let at = 5 + index * 16
            let nameStart = readUInt32(out, at: at)
            let nameLen = readUInt32(out, at: at + 4)
            let dataStart = readUInt32(out, at: at + 8)
            let dataLen = readUInt32(out, at: at + 12)
            let path = String(decoding: raw[nameStart ..< nameStart + nameLen], as: UTF8.self)
            files[path] = Data(bytes[base + dataStart ..< base + dataStart + dataLen])
        }
        return files
    }

    private static func readUInt32(_ bytes: [UInt8], at index: Int) -> Int {
        Int(UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8) | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24))
    }
}
