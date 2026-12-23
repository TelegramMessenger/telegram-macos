import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if canImport(Darwin) || canImport(Glibc)
package enum ModelInputFile {
    package static func openReadOnly(_ path: String, maximumSize: Int64) -> FileHandle? {
        checkedFile(path, maximumSize: maximumSize, followLinks: true)?.file
    }

    private static func checkedFile(_ path: String, maximumSize: Int64, followLinks: Bool) -> (file: FileHandle, length: Int64)? {
        guard !path.utf8.contains(0) else { return nil }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | (followLinks ? 0 : O_NOFOLLOW))
        guard descriptor >= 0 else { return nil }
        guard let length = size(descriptor, maximumSize: maximumSize) else {
            close(descriptor)
            return nil
        }
        return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), length)
    }

    package static func size(_ descriptor: Int32, maximumSize: Int64) -> Int64? {
        let flags = fcntl(descriptor, F_GETFL)
        var info = stat()
        guard flags >= 0, flags & O_ACCMODE == O_RDONLY,
              fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= maximumSize else { return nil }
        return Int64(info.st_size)
    }

    package static func readLedger(_ path: String, limit: Int) -> Data? {
        guard let (file, length) = checkedFile(path, maximumSize: Int64(limit), followLinks: false) else { return nil }
        defer { file.closeFile() }
        var bytes = [UInt8](repeating: 0, count: Int(length))
        guard read(file.fileDescriptor, &bytes, bytes.count) == bytes.count else { return nil }
        return Data(bytes)
    }

    package static func unlinkLedger(_ path: String) { unlink(path) }

    package static func visit(_ descriptor: Int32, size: Int64, consume: ([UInt8]) -> Void) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var offset: Int64 = 0
        while offset < size {
            let length = min(buffer.count, Int(size - offset))
            let count = pread(descriptor, &buffer, length, off_t(offset))
            guard count > 0, count <= length else { return false }
            consume(Array(buffer[..<count]))
            offset += Int64(count)
        }
        return true
    }
}
#endif
