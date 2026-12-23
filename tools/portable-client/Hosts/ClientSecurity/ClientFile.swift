import ClientPlatform
import Foundation
import PortablePOSIX

public struct ClientVaultError: Error, CustomStringConvertible {
    public let description: String

    init(_ description: String) { self.description = description }
}

enum ClientFile {
    static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }

    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    static func replace(_ path: String, with data: Data) throws {
        let next = "\(path).\(UInt32.random(in: 0 ... .max))"
        let file = posix_open(next, POSIX_O_WRONLY | POSIX_O_CREAT | POSIX_O_EXCL, 0o600)
        guard file >= 0 else { throw ClientVaultError("\(path) could not be written") }
        let old = posix_open(path, POSIX_O_WRONLY, 0)
        defer { if old >= 0 { _ = posix_close(old) } }
        guard write(data, to: file), posix_rename(next, path) == 0 else {
            _ = posix_unlink(next)
            throw ClientVaultError("\(path) could not be written")
        }
        if settle(URL(fileURLWithPath: path).deletingLastPathComponent().path) { scrub(old) }
    }

    private static func settle(_ folder: String) -> Bool {
        let directory = posix_open(folder, POSIX_O_RDONLY, 0)
        guard directory >= 0 else { return false }
        defer { _ = posix_close(directory) }
        return posix_fsync(directory) == 0
    }

    static func shred(_ path: String) throws {
        let file = posix_open(path, POSIX_O_WRONLY, 0)
        scrub(file)
        if file >= 0 { _ = posix_close(file) }
        guard posix_unlink(path) == 0 || !exists(path) else { throw ClientVaultError("\(path) could not be deleted") }
    }

    private static func scrub(_ file: Int32) {
        let size = file < 0 ? 0 : posix_lseek(file, 0, 2)
        guard size > 0, size < 65536, posix_lseek(file, 0, 0) == 0 else { return }
        _ = posix_write(file, [UInt8](random(Int(size))), Int(size))
        _ = posix_fsync(file)
    }

    private static func write(_ data: Data, to file: Int32) -> Bool {
        let done = posix_write(file, [UInt8](data), data.count) == data.count && posix_fsync(file) == 0
        return posix_close(file) == 0 && done
    }

    static func protected(_ data: Data) throws -> Data {
        guard let result = pass(data, { client_protect($0, Int32($0.count), &$1, Int32($1.count)) }) else { throw ClientVaultError("the storage key could not be protected") }
        return result
    }

    static func opened(_ data: Data) throws -> Data {
        guard let result = pass(data, { client_unprotect($0, Int32($0.count), &$1, Int32($1.count)) }) else { throw ClientVaultError("the storage key belongs to another user or is damaged") }
        return result
    }

    private static func pass(_ data: Data, _ change: ([UInt8], inout [UInt8]) -> Int32) -> Data? {
        var result = [UInt8](repeating: 0, count: data.count + 1024)
        let count = change([UInt8](data), &result)
        return count > 0 ? Data(result.prefix(Int(count))) : nil
    }
}
