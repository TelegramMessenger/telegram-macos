import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Musl)
import Musl
#endif

public extension PlatformRegularFiles {
    func openFile(_ path: String) throws -> PlatformOpenFile { try PlatformOpenFile(path, folder: false) }

    func openFolder(_ path: String) throws -> PlatformOpenFile { try PlatformOpenFile(path, folder: true) }
}

public final class PlatformOpenFile {
    public enum Kind { case file, folder, other }

    public let kind: Kind
    public let size: Int
    public let links: Int

    public func read(upTo count: Int) throws -> Data {
        var data = Data(capacity: min(count, size))
        while data.count < count {
            let chunk = try readChunk(upTo: min(1 << 20, count - data.count))
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        return data
    }

    #if os(Windows)
    private let handle: HANDLE
    private let volume: DWORD
    private let identifier: UInt64

    fileprivate convenience init(_ path: String, folder: Bool) throws {
        let name = path.split { $0 == "/" || $0 == "\\" }.last ?? ""
        guard !path.utf8.contains(0), name.count <= 2 || !name.contains(":") else { throw POSIXError(.ENOENT) }
        try self.init(Array(path.utf16))
        guard kind == .folder || !folder else { throw POSIXError(.ENOTDIR) }
    }

    private init(_ path: [WCHAR]) throws {
        guard let handle = CreateFileW(path + [0], GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING),
                                       DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT), nil), handle != INVALID_HANDLE_VALUE else {
            switch Int32(bitPattern: GetLastError()) {
            case ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND: throw POSIXError(.ENOENT)
            case ERROR_ACCESS_DENIED: throw POSIXError(.EACCES)
            default: throw POSIXError(.EIO)
            }
        }
        var info = BY_HANDLE_FILE_INFORMATION()
        let isKnown = GetFileType(handle) == DWORD(FILE_TYPE_DISK) && GetFileInformationByHandle(handle, &info)
        guard info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else {
            CloseHandle(handle)
            throw POSIXError(.EACCES)
        }
        self.handle = handle
        kind = !isKnown ? .other : info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 ? .folder : .file
        size = Int(info.nFileSizeHigh) << 32 | Int(info.nFileSizeLow)
        links = Int(info.nNumberOfLinks)
        volume = info.dwVolumeSerialNumber
        identifier = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
    }

    deinit { CloseHandle(handle) }

    private func readChunk(upTo limit: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: limit)
        var count: DWORD = 0
        guard ReadFile(handle, &bytes, DWORD(limit), &count, nil) else { throw CocoaError(.fileReadUnknown) }
        return Data(bytes.prefix(Int(count)))
    }

    public func forEachMember(_ body: (_ name: String?, _ open: () -> PlatformOpenFile?) throws -> Void) rethrows -> Bool {
        var folder = [WCHAR](repeating: 0, count: 1 << 15)
        let length = Int(GetFinalPathNameByHandleW(handle, &folder, DWORD(folder.count), 0))
        guard length > 0, length < folder.count else { return false }
        folder.removeLast(folder.count - length)
        if folder.last != 0x5c { folder.append(0x5c) }
        var listing = [UInt64](repeating: 0, count: 1 << 13)
        var query = FileIdBothDirectoryRestartInfo
        while GetFileInformationByHandleEx(handle, query, &listing, DWORD(listing.count * 8)) {
            query = FileIdBothDirectoryInfo
            var entry = 0, next = 0
            repeat {
                next = Int(UInt32(truncatingIfNeeded: listing[entry]))
                let units = Int(listing[entry + 7] >> 32) / 2
                guard next % 8 == 0, units <= (listing.count - entry - 13) * 4 else { return false }
                let name = (0 ..< units).map { WCHAR(truncatingIfNeeded: listing[entry + 13 + $0 / 4] >> ($0 % 4 * 16)) }
                let identifier = listing[entry + 12]
                if name != [0x2e], name != [0x2e, 0x2e] {
                    let text = String(decoding: name, as: UTF16.self)
                    try body(Array(text.utf16) == name ? text : nil) {
                        guard let member = try? PlatformOpenFile(folder + name), member.volume == volume, member.identifier == identifier else { return nil }
                        return member
                    }
                }
                entry += next / 8
                guard entry <= listing.count - 13 else { return false }
            } while next > 0
        }
        return GetLastError() == DWORD(ERROR_NO_MORE_FILES)
    }
    #else
    private let descriptor: Int32

    fileprivate convenience init(_ path: String, folder: Bool) throws {
        guard !path.utf8.contains(0) else { throw POSIXError(.ENOENT) }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (folder ? O_DIRECTORY : O_NONBLOCK))
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        self.init(descriptor)
    }

    private init(_ descriptor: Int32) {
        self.descriptor = descriptor
        var info = stat()
        let type = fstat(descriptor, &info) == 0 ? info.st_mode & mode_t(S_IFMT) : 0
        kind = type == mode_t(S_IFREG) ? .file : type == mode_t(S_IFDIR) ? .folder : .other
        size = Int(info.st_size)
        links = Int(info.st_nlink)
    }

    deinit { close(descriptor) }

    private func readChunk(upTo limit: Int) throws -> Data {
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        if #available(macOS 10.15.4, *) { return try file.read(upToCount: limit) ?? Data() }
        return file.readData(ofLength: limit)
    }

    public func forEachMember(_ body: (_ name: String?, _ open: () -> PlatformOpenFile?) throws -> Void) rethrows -> Bool {
        let duplicate = dup(descriptor)
        guard duplicate >= 0 else { return false }
        guard let directory = fdopendir(duplicate) else {
            close(duplicate)
            return false
        }
        defer { closedir(directory) }
        rewinddir(directory)
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 }
            let name = Self.name(of: &entry.pointee)
            if name == "." || name == ".." { continue }
            try body(name) {
                guard let name else { return nil }
                let member = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                return member >= 0 ? PlatformOpenFile(member) : nil
            }
        }
    }

    private static func name(of entry: inout dirent) -> String? {
        let characters = Mirror(reflecting: entry.d_name).children.map { $0.value as? CChar ?? 0 }
        guard let length = characters.firstIndex(of: 0), length > 0 else { return nil }
        let bytes = characters[..<length].map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self)
        return Array(name.utf8) == bytes ? name : nil
    }
    #endif
}
