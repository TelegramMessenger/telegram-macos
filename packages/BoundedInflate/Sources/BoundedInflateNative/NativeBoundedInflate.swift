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
        let input = [UInt8](data)
        let limit = maximumOutputSize + 1
        var capacity = min(limit, max(16384, input.count * 4))
        if format == .gzip, input.count >= 4 {
            let trailer = input.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            if trailer > 0 && trailer <= maximumOutputSize {
                capacity = max(capacity, trailer)
            }
        }
        while true {
            var output = [UInt8](repeating: 0, count: capacity)
            var written = 0
            let status = telegram_zlib_inflate_fit(input, input.count, &output, output.count, window, &written)
            if status == 1 {
                guard written <= maximumOutputSize else { return nil }
                return Data(output.prefix(written))
            }
            guard status == -1, capacity < limit else { return nil }
            capacity = min(limit, capacity * 2)
        }
        #endif
    }
}
