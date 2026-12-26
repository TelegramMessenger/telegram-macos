import Foundation

#if !os(Windows)
private let readBytes: (Int32, UnsafeMutableRawPointer?, Int) -> Int = read
private let writeBytes: (Int32, UnsafeRawPointer?, Int) -> Int = write
private let closeFile: (Int32) -> Int32 = close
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

    init(writing path: String) throws {
        guard FileManager.default.createFile(atPath: path, contents: nil), let handle = FileHandle(forWritingAtPath: path) else { throw ZipError.zipFail }
        self.handle = handle
    }

    func read(_ buffer: inout [UInt8]) throws -> Int {
        guard let data = try? handle.read(upToCount: buffer.count) ?? Data() else { throw ZipError.zipFail }
        buffer.replaceSubrange(0 ..< data.count, with: data)
        return data.count
    }

    func write(_ bytes: [UInt8], count: Int) throws {
        guard (try? handle.write(contentsOf: bytes.prefix(count))) != nil else { throw ZipError.zipFail }
    }

    func replace(_ bytes: [UInt8], at offset: UInt64) throws {
        guard (try? handle.seek(toOffset: offset)) != nil else { throw ZipError.zipFail }
        try write(bytes, count: bytes.count)
        guard (try? handle.seekToEnd()) != nil else { throw ZipError.zipFail }
    }

    @discardableResult
    func close() -> Bool {
        (try? handle.close()) != nil
    }
    #else
    let descriptor: Int32

    init(descriptor: Int32) { self.descriptor = descriptor }

    init?(reading path: String) throws {
        descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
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

    init(writing path: String) throws {
        descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        guard descriptor >= 0 else { throw ZipError.zipFail }
    }

    func read(_ buffer: inout [UInt8]) throws -> Int {
        while true {
            let count = readBytes(descriptor, &buffer, buffer.count)
            if count >= 0 { return count }
            guard errno == EINTR else { throw ZipError.zipFail }
        }
    }

    func write(_ bytes: [UInt8], count: Int) throws {
        var bytes = bytes, left = count
        while left > 0 {
            let written = writeBytes(descriptor, bytes, left)
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { throw ZipError.zipFail }
            left -= written
            if left > 0 { bytes.removeFirst(written) }
        }
    }

    func replace(_ bytes: [UInt8], at offset: UInt64) throws {
        guard pwrite(descriptor, bytes, bytes.count, off_t(offset)) == bytes.count else { throw ZipError.zipFail }
    }

    @discardableResult
    func close() -> Bool {
        closeFile(descriptor) == 0
    }
    #endif
}
