import Foundation
#if os(Windows)
import WinSDK
#endif

package enum ExportFiles {}

#if os(Windows)
extension ExportFiles {
    private static func nativePath(_ path: String) -> String {
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(Array(path.utf16) + [0], DWORD(buffer.count), &buffer, nil))
        let full = length > 0 && length < buffer.count ? String(decoding: buffer[..<length], as: UTF16.self) : path
        if full.hasPrefix("\\\\?\\") || full.hasPrefix("\\\\.\\") { return full }
        if full.hasPrefix("\\\\") { return "\\\\?\\UNC\\" + full.dropFirst(2) }
        return "\\\\?\\" + full
    }

    static func extendedPath(_ path: String) -> [UInt16] {
        Array(nativePath(path).utf16) + [0]
    }

    package static func openForWriting(to url: URL) throws -> FileHandle {
        try FileHandle(forWritingTo: URL(fileURLWithPath: nativePath(url.path)))
    }

    package static func writeUTF8(_ string: String, to handle: FileHandle) throws {
        try writeBytes(Array(string.utf8), to: handle)
    }

    package static func writeBytes(_ bytes: [UInt8], to handle: FileHandle) throws {
        try handle.write(contentsOf: Data(bytes))
    }

    static func availableCapacity(_ url: URL) -> Int64? {
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(extendedPath(url.path), &available, nil, nil) else { return nil }
        return Int64(clamping: available.QuadPart)
    }
}
#else
extension ExportFiles {
    package static func openForWriting(to url: URL) throws -> FileHandle {
        try FileHandle(forWritingTo: url)
    }

    package static func writeUTF8(_ string: String, to handle: FileHandle) throws {
        try writeBytes(Array(string.utf8), to: handle)
    }

    package static func writeBytes(_ bytes: [UInt8], to handle: FileHandle) throws {
        var pending = bytes
        while !pending.isEmpty {
            var written = 0
            while true {
                let result = Foundation.write(handle.fileDescriptor, pending, pending.count)
                if result >= 0 {
                    written = result
                    break
                }
                if errno != EINTR {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            }
            guard written > 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
            }
            pending.removeFirst(written)
        }
    }

    #if os(Linux) || os(Android)
    static func availableCapacity(_ url: URL) -> Int64? {
        var info = statvfs()
        guard statvfs(url.path, &info) == 0 else { return nil }
        let (bytes, overflow) = UInt64(info.f_bavail).multipliedReportingOverflow(by: UInt64(info.f_frsize))
        guard !overflow else { return Int64.max }
        return bytes > UInt64(Int64.max) ? Int64.max : Int64(bytes)
    }
    #else
    static func availableCapacity(_ url: URL) -> Int64? {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let value = values.volumeAvailableCapacityForImportantUsage, value > 0 {
            return value
        }
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]), let value = values.volumeAvailableCapacity {
            return Int64(value)
        }
        return nil
    }
    #endif
}
#endif
