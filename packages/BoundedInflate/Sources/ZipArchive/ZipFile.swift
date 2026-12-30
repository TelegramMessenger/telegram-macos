import Foundation
#if !os(Windows)
private func readBytes(_ descriptor: Int32, _ buffer: inout [UInt8]) -> Int { read(descriptor, &buffer, buffer.count) }
private func closeFile(_ descriptor: Int32) -> Int32 { close(descriptor) }
#endif

struct ZipFile {
    #if os(Windows)
    let handle: FileHandle

    init(handle: FileHandle) { self.handle = handle }

    init?(reading path: String) throws {
        guard !ZipSource.isLink(path), !ZipSource.isDirectory(path) else { return nil }
        guard let handle = FileHandle(forReadingAtPath: path) else { throw ZipError.zipFail }
        self.handle = handle
    }

    func read(_ buffer: inout [UInt8]) throws -> Int {
        guard let data = try? handle.read(upToCount: buffer.count) ?? Data() else { throw ZipError.zipFail }
        buffer.replaceSubrange(0 ..< data.count, with: data)
        return data.count
    }

    @discardableResult
    func close() -> Bool {
        (try? handle.close()) != nil
    }
    #else
    let descriptor: Int32

    init(descriptor: Int32) { self.descriptor = descriptor }

    init?(reading path: String) throws {
        descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            guard errno == ELOOP else { throw ZipError.zipFail }
            return nil
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            close()
            throw ZipError.zipFail
        }
        guard status.st_mode & S_IFMT == S_IFREG else {
            close()
            return nil
        }
    }

    func read(_ buffer: inout [UInt8]) throws -> Int {
        while true {
            let count = readBytes(descriptor, &buffer)
            if count >= 0 { return count }
            guard errno == EINTR else { throw ZipError.zipFail }
        }
    }

    @discardableResult
    func close() -> Bool {
        closeFile(descriptor) == 0
    }
    #endif
}
