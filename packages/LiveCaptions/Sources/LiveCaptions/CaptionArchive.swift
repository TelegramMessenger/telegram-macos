import CommonCrypto
import Foundation
import zlib

public enum CaptionArchiveError: Error, Equatable {
    case unreadable
    case unwritable
    case corrupt
    case tooLarge
}

public struct CaptionArchiveDigest: Equatable {
    public let size: Int64
    public let sha256: String
}

public struct CaptionSha256 {
    private var context = CC_SHA256_CTX()

    public init() {
        CC_SHA256_Init(&self.context)
    }

    public mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, bytes.count > 0 else {
            return
        }
        CC_SHA256_Update(&self.context, base, CC_LONG(bytes.count))
    }

    public mutating func finish() -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &self.context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum CaptionArchive {
    private static let chunkSize = 1 << 20

    public static func digest(of url: URL, maximumSize: Int64) throws -> CaptionArchiveDigest {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw CaptionArchiveError.unreadable
        }
        defer { handle.closeFile() }
        var hash = CaptionSha256()
        var size: Int64 = 0
        while true {
            let chunk = handle.readData(ofLength: chunkSize)
            if chunk.isEmpty {
                break
            }
            size += Int64(chunk.count)
            if size > maximumSize {
                throw CaptionArchiveError.tooLarge
            }
            chunk.withUnsafeBytes { hash.update($0) }
        }
        return CaptionArchiveDigest(size: size, sha256: hash.finish())
    }

    public static func gunzip(from source: URL, to destination: URL, maximumInputSize: Int64, maximumOutputSize: Int64) throws -> (input: CaptionArchiveDigest, output: CaptionArchiveDigest) {
        guard let input = try? FileHandle(forReadingFrom: source) else {
            throw CaptionArchiveError.unreadable
        }
        defer { input.closeFile() }
        try? FileManager.default.removeItem(at: destination)
        guard FileManager.default.createFile(atPath: destination.path, contents: nil), let output = try? FileHandle(forWritingTo: destination) else {
            throw CaptionArchiveError.unwritable
        }
        var completed = false
        defer {
            output.closeFile()
            if !completed {
                try? FileManager.default.removeItem(at: destination)
            }
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw CaptionArchiveError.corrupt
        }
        defer { inflateEnd(&stream) }
        var inputHash = CaptionSha256()
        var outputHash = CaptionSha256()
        var inputSize: Int64 = 0
        var outputSize: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var ended = false
        while true {
            let chunk = input.readData(ofLength: chunkSize)
            if chunk.isEmpty {
                break
            }
            inputSize += Int64(chunk.count)
            guard inputSize <= maximumInputSize else {
                throw CaptionArchiveError.tooLarge
            }
            chunk.withUnsafeBytes { inputHash.update($0) }
            guard !ended else {
                throw CaptionArchiveError.corrupt
            }
            try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress!)
                stream.avail_in = uInt(raw.count)
                repeat {
                    let (status, produced) = buffer.withUnsafeMutableBufferPointer { out -> (Int32, Int) in
                        stream.next_out = out.baseAddress!
                        stream.avail_out = uInt(out.count)
                        let status = inflate(&stream, Z_NO_FLUSH)
                        return (status, out.count - Int(stream.avail_out))
                    }
                    guard status == Z_OK || status == Z_STREAM_END || (status == Z_BUF_ERROR && produced == 0) else {
                        throw CaptionArchiveError.corrupt
                    }
                    if produced > 0 {
                        outputSize += Int64(produced)
                        guard outputSize <= maximumOutputSize else {
                            throw CaptionArchiveError.tooLarge
                        }
                        let block = buffer.withUnsafeBytes { Data($0.prefix(produced)) }
                        block.withUnsafeBytes { outputHash.update($0) }
                        output.write(block)
                    }
                    if status == Z_STREAM_END {
                        ended = true
                        guard stream.avail_in == 0 else {
                            throw CaptionArchiveError.corrupt
                        }
                        break
                    }
                    if status == Z_BUF_ERROR {
                        break
                    }
                } while stream.avail_in > 0 || stream.avail_out == 0
            }
        }
        guard ended else {
            throw CaptionArchiveError.corrupt
        }
        completed = true
        return (CaptionArchiveDigest(size: inputSize, sha256: inputHash.finish()), CaptionArchiveDigest(size: outputSize, sha256: outputHash.finish()))
    }
}
