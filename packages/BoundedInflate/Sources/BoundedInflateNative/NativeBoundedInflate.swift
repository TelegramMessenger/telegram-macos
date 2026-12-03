import Foundation
import zlib

public enum NativeBoundedInflate {
    public enum Format {
        case automatic
        case gzip
        case zlib
        case raw
    }

    public static func decompress(_ data: Data, format: Format = .automatic, maximumOutputSize: Int) -> Data? {
        guard !data.isEmpty, data.count <= 16 * 1024 * 1024, maximumOutputSize >= 0, maximumOutputSize <= 32 * 1024 * 1024 else { return nil }
        let window: Int32
        switch format {
        case .automatic: window = 47
        case .gzip: window = 31
        case .zlib: window = 15
        case .raw: window = -15
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, window, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        return data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress!)
            stream.avail_in = uInt(input.count)
            var output = Data(count: min(maximumOutputSize + 1, max(16384, data.count * 4)))
            while true {
                let status = output.withUnsafeMutableBytes { destination -> Int32 in
                    stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress!.advanced(by: Int(stream.total_out))
                    stream.avail_out = uInt(destination.count - Int(stream.total_out))
                    return inflate(&stream, Z_FINISH)
                }
                guard stream.total_out <= maximumOutputSize else { return nil }
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else { return nil }
                    output.count = Int(stream.total_out)
                    return output
                }
                guard status == Z_BUF_ERROR, stream.avail_out == 0, output.count <= maximumOutputSize else { return nil }
                output.count = min(maximumOutputSize + 1, output.count * 2)
            }
        }
    }
}
