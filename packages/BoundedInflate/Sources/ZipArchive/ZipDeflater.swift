#if os(Windows)
import PlatformServices
#else
import ZipDeflate
#endif

final class ZipDeflater {
    #if os(Windows)
    static let sizeLimit = UInt64(Int32.max) - 65536
    private var deflate = PlatformDeflate(isRaw: true), checksum = PlatformCRC32()
    private var seen = [Bool](repeating: false, count: 256)
    #else
    static let sizeLimit = UInt64(UInt32.max)
    private static let outputSize = 65536
    private let deflater: OpaquePointer
    private var output = [UInt8](repeating: 0, count: ZipDeflater.outputSize), written = 0
    #endif

    init() throws {
        #if !os(Windows)
        guard let deflater = telegram_zip_deflater_create() else { throw ZipError.zipFail }
        self.deflater = deflater
        #endif
    }

    deinit {
        #if !os(Windows)
        telegram_zip_deflater_free(deflater)
        #endif
    }

    var crc: UInt32 {
        #if os(Windows)
        return checksum.value
        #else
        return telegram_zip_deflater_crc(deflater)
        #endif
    }

    var isText: Bool {
        #if os(Windows)
        let bytes = seen.indices.filter { seen[$0] }
        return !bytes.contains { $0 < 7 || 14 ..< 26 ~= $0 || 28 ..< 32 ~= $0 } && bytes.contains { $0 >= 32 || [9, 10, 13].contains($0) }
        #else
        return telegram_zip_deflater_is_text(deflater) != 0
        #endif
    }

    func run(_ input: [UInt8], count: Int, write: ([UInt8], Int) throws -> Void) throws {
        #if os(Windows)
        let bytes = count < input.count ? Array(input[..<count]) : input
        checksum.update(bytes)
        for byte in bytes { seen[Int(byte)] = true }
        if count > 0 { deflate.write(bytes) } else { deflate.finish() }
        let output = deflate.takeOutput()
        try write(output, output.count)
        #else
        var consumed = 0, result = telegram_zip_deflate_more
        repeat {
            if written == Self.outputSize {
                try write(output, written)
                written = 0
            }
            guard consumed < count || count == 0 else { return }
            result = telegram_zip_deflater_run(deflater, input, count, &consumed, &output, Self.outputSize, &written, count == 0 ? 1 : 0)
            guard result != telegram_zip_deflate_failed else { throw ZipError.zipFail }
        } while result != telegram_zip_deflate_finished
        try write(output, written)
        #endif
    }
}
