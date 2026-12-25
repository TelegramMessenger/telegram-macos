import Foundation
#if os(macOS)
import zlib
#elseif os(Windows)
import BoundedInflate
#else
import Zlib
#endif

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
        #if os(macOS)
        var stream = z_stream()
        guard let input = CFDataCreateMutableCopy(nil, 0, data as CFData),
              let output = CFDataCreateMutable(nil, 0),
              inflateInit2_(&stream, window, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        return withExtendedLifetime(input) {
            defer { inflateEnd(&stream) }
            stream.next_in = CFDataGetMutableBytePtr(input)
            stream.avail_in = uInt(data.count)
            var capacity = min(maximumOutputSize + 1, max(16384, data.count * 4))
            while true {
                CFDataSetLength(output, capacity)
                guard let destination = CFDataGetMutableBytePtr(output) else { return nil }
                stream.next_out = destination.advanced(by: Int(stream.total_out))
                stream.avail_out = uInt(capacity - Int(stream.total_out))
                let status = inflate(&stream, Z_FINISH)
                stream.next_out = nil
                guard stream.total_out <= maximumOutputSize else { return nil }
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else { return nil }
                    let count = Int(stream.total_out)
                    CFDataSetLength(output, count)
                    guard count > 0, let bytes = CFDataGetMutableBytePtr(output) else { return Data() }
                    return Data(bytesNoCopy: bytes, count: count, deallocator: .custom { _, _ in withExtendedLifetime(output) {} })
                }
                guard status == Z_BUF_ERROR, stream.avail_out == 0, capacity <= maximumOutputSize else { return nil }
                capacity = min(maximumOutputSize + 1, capacity * 2)
            }
        }
        #elseif os(Windows)
        let boundedFormat: BoundedInflate.Format
        switch format {
        case .automatic: boundedFormat = .automatic
        case .gzip: boundedFormat = .gzip
        case .zlib: boundedFormat = .zlib
        case .raw: boundedFormat = .raw
        }
        return BoundedInflate.decompress(data, format: boundedFormat, maximumOutputSize: maximumOutputSize)
        #else
        var output: UnsafeMutablePointer<UInt8>?
        var written = 0
        let ok = data.withContiguousStorageIfAvailable { buffer in
            telegram_zlib_inflate_bounded(buffer.baseAddress, buffer.count, window, maximumOutputSize, &output, &written) == 1
        } ?? {
            let input = [UInt8](data)
            return telegram_zlib_inflate_bounded(input, input.count, window, maximumOutputSize, &output, &written) == 1
        }()
        guard ok, written <= maximumOutputSize else { return nil }
        guard written > 0, let bytes = output else { return Data() }
        return Data(bytesNoCopy: bytes, count: written, deallocator: .free)
        #endif
    }
}
