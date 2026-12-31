import ContentDigest
import Foundation
import MediaDecodeValidation
import PlatformServices

struct MediaDecodeFile {
    let handle: FileHandle
    let size: Int64
    let fingerprint: String
    let key: String

    init(path: String) throws(MediaDecodeError) {
        guard let file = Platform.current.regularFiles.openReadOnlyWithIdentity(path, maximumBytes: MediaDecodeLimits.maximumInputBytes),
              MediaDecodeInput.accepts(size: file.size) else { throw .rejected }
        guard let fingerprint = MediaDecodeInput.fingerprint(file: file.handle, size: file.size) else { throw .interrupted }
        handle = file.handle
        size = file.size
        self.fingerprint = fingerprint
        key = MediaDecodeInput.digest(Data("file:\(file.identity):\(fingerprint)".utf8))
    }

    var digest: String? { MediaDecodeInput.contentKey(file: handle, size: size) }

    func readChunk(at offset: Int64, count: Int, allowEmpty: Bool = true) -> Data? {
        MediaDecodeInput.readChunk(file: handle, at: offset, count: count, allowEmpty: allowEmpty)
    }
}

enum MediaDecodeInput {
    static func accepts(size: Int64) -> Bool { size > 0 && size <= MediaDecodeLimits.maximumInputBytes }

    static func digest(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    static func readChunk(file: FileHandle, at offset: Int64, count: Int, allowEmpty: Bool = true) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        let read = Platform.current.regularFiles.readChunk(file, at: offset, count: count, into: &bytes)
        let minimum = allowEmpty ? 0 : 1
        return read.flatMap { (minimum ... count).contains($0) ? Data(bytes.prefix($0)) : nil }
    }

    static func fingerprint(file: FileHandle, size: Int64) -> String? {
        guard accepts(size: size) else { return nil }
        var data = MediaDecodeWire.encode([size])
        let length = Int(min(size, 4096))
        for offset: Int64 in size > 4096 ? [0, size - Int64(length)] : [0] {
            guard let chunk = readChunk(file: file, at: offset, count: length), chunk.count == length else { return nil }
            data.append(chunk)
        }
        return digest(data)
    }

    static func contentKey(file: FileHandle, size: Int64) -> String? {
        let files = Platform.current.regularFiles
        var digest = SHA256Digest()
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        var offset: Int64 = 0
        while offset < size {
            let length = min(bytes.count, Int(size - offset))
            guard let count = files.readChunk(file, at: offset, count: length, into: &bytes), count > 0 else { return nil }
            digest.update(count == bytes.count ? bytes : Array(bytes[..<count]))
            offset += Int64(count)
        }
        return SHA256Digest.hexadecimal(digest.finalize())
    }
}
