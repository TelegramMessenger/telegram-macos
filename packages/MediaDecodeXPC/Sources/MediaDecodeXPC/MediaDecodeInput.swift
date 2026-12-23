import ContentDigest
import Foundation
import MediaDecodeValidation
import PlatformServices

struct MediaDecodeFile {
    let handle: FileHandle
    let size: Int64
    let fingerprint: String
    let key: String

    init?(path: String) {
        guard let file = Platform.current.regularFiles.openReadOnlyWithIdentity(path, maximumBytes: MediaDecodeLimits.maximumInputBytes),
              let fingerprint = MediaDecodeInput.fingerprint(file: file.handle.fileDescriptor, size: file.size) else { return nil }
        handle = file.handle
        size = file.size
        self.fingerprint = fingerprint
        key = MediaDecodeInput.digest(Data("file:\(file.identity):\(fingerprint)".utf8))
    }

    var digest: String? { MediaDecodeInput.contentKey(file: handle.fileDescriptor, size: size) }
}

enum MediaDecodeInput {
    static func accepts(size: Int64) -> Bool { size > 0 && size <= MediaDecodeLimits.maximumInputBytes }

    static func digest(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    static func fingerprint(file: Int32, size: Int64) -> String? {
        guard accepts(size: size) else { return nil }
        let files = Platform.current.regularFiles
        var data = MediaDecodeWire.encode([size])
        let length = Int(min(size, 4096))
        let offsets: [Int64] = size > 4096 ? [0, size - Int64(length)] : [0]
        for offset in offsets {
            var bytes = [UInt8](repeating: 0, count: length)
            guard files.readChunk(file, at: offset, count: length, into: &bytes) == length else { return nil }
            data.append(contentsOf: bytes)
        }
        return digest(data)
    }

    static func contentKey(file: Int32, size: Int64) -> String? {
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
