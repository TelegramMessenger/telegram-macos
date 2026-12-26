import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#elseif canImport(Musl)
import Musl
#endif

public final class VoiceFile {
    public let path: String
    public private(set) var data: Data
    public private(set) var isStored = true

    public init(path: String, data: Data = Data()) {
        self.path = path
        self.data = data
    }

    public func replace(with data: Data) -> Bool {
        isStored = (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
        if isStored { self.data = data }
        return isStored
    }

    public func append(_ chunk: Data) {
        data.append(chunk)
        _ = store()
    }

    public func store() -> Bool {
        if !FileManager.default.fileExists(atPath: path) {
            _ = FileManager.default.createFile(atPath: path, contents: nil, attributes: nil)
        }
        isStored = writeMissing()
        return isStored
    }

    var storedDuration: Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber
        return Double(oggOpusSamples(inWholePagesOf: [UInt8](data.prefix(size?.intValue ?? 0)))) / Double(voiceSampleRate)
    }

    #if os(Windows)
    private func writeMissing() -> Bool {
        guard let file = FileHandle(forWritingAtPath: path) else { return false }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd(), (try? file.write(contentsOf: data.dropFirst(Int(end)))) != nil else { return false }
        try? file.synchronize()
        return true
    }
    #else
    private func writeMissing() -> Bool {
        let descriptor = open(path, O_WRONLY | O_APPEND)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        let end = lseek(descriptor, 0, SEEK_END)
        guard end >= 0 else { return false }
        var pending = [UInt8](data.dropFirst(Int(end)))[...]
        while !pending.isEmpty {
            let written = writeBytes(descriptor, Array(pending))
            if written > 0 {
                pending = pending.dropFirst(written)
            } else if written == 0 || errno != EINTR {
                break
            }
        }
        fsync(descriptor)
        return pending.isEmpty
    }

    private func writeBytes(_ descriptor: Int32, _ bytes: [UInt8]) -> Int {
        #if canImport(Glibc)
        return Glibc.write(descriptor, bytes, bytes.count)
        #elseif canImport(Android)
        return Android.write(descriptor, bytes, bytes.count)
        #elseif canImport(Musl)
        return Musl.write(descriptor, bytes, bytes.count)
        #else
        return Darwin.write(descriptor, bytes, bytes.count)
        #endif
    }
    #endif
}
