import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public final class VoiceFile {
    public let path: String
    public private(set) var data: Data

    public init(path: String, data: Data = Data()) {
        self.path = path
        self.data = data
    }

    public func replace(with data: Data) -> Bool {
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            return false
        }
        self.data = data
        return true
    }

    public func append(_ chunk: Data) {
        if !FileManager.default.fileExists(atPath: path) {
            _ = FileManager.default.createFile(atPath: path, contents: data, attributes: nil)
        }
        write([UInt8](chunk))
        data.append(chunk)
    }

    #if os(Windows)
    private func write(_ bytes: [UInt8]) {
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        guard (try? file.seekToEnd()) != nil, (try? file.write(contentsOf: Data(bytes))) != nil else { return }
        try? file.synchronize()
    }
    #else
    private func write(_ bytes: [UInt8]) {
        let descriptor = open(path, O_WRONLY | O_APPEND)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var pending = bytes[...]
        while !pending.isEmpty {
            let written = writeBytes(descriptor, Array(pending))
            if written > 0 {
                pending = pending.dropFirst(written)
            } else if written == 0 || errno != EINTR {
                break
            }
        }
        fsync(descriptor)
    }

    private func writeBytes(_ descriptor: Int32, _ bytes: [UInt8]) -> Int {
        #if canImport(Glibc)
        return Glibc.write(descriptor, bytes, bytes.count)
        #elseif canImport(Musl)
        return Musl.write(descriptor, bytes, bytes.count)
        #else
        return Darwin.write(descriptor, bytes, bytes.count)
        #endif
    }
    #endif
}
