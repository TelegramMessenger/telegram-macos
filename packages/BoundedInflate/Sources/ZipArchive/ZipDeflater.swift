#if os(Windows)
import PlatformServices

final class ZipDeflater {
    static let sizeLimit = UInt64(Int32.max) - 65536

    private var deflate = PlatformDeflate(isRaw: true), checksum = PlatformCRC32()
    private var seen = [Bool](repeating: false, count: 256)

    var crc: UInt32 { checksum.value }
    var isText: Bool {
        let bytes = seen.indices.filter { seen[$0] }
        return !bytes.contains { $0 < 7 || 14 ..< 26 ~= $0 || 28 ..< 32 ~= $0 } && bytes.contains { $0 >= 32 || [9, 10, 13].contains($0) }
    }

    init() throws {}

    func run(_ input: [UInt8], count: Int, write: ([UInt8], Int) throws -> Void) throws {
        let bytes = count < input.count ? Array(input[..<count]) : input
        checksum.update(bytes)
        for byte in bytes { seen[Int(byte)] = true }
        if count > 0 { deflate.write(bytes) } else { deflate.finish() }
        let output = deflate.takeOutput()
        try write(output, output.count)
    }
}
#else
import ZipDeflate

final class ZipDeflater {
    static let sizeLimit = UInt64(UInt32.max)
    private static let outputSize = 65536

    private let deflater: OpaquePointer
    private var output = [UInt8](repeating: 0, count: ZipDeflater.outputSize), written = 0

    var crc: UInt32 { telegram_zip_deflater_crc(deflater) }
    var isText: Bool { telegram_zip_deflater_is_text(deflater) != 0 }

    init() throws {
        guard let deflater = telegram_zip_deflater_create() else { throw ZipError.zipFail }
        self.deflater = deflater
    }

    deinit {
        telegram_zip_deflater_free(deflater)
    }

    func run(_ input: [UInt8], count: Int, write: ([UInt8], Int) throws -> Void) throws {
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
    }
}
#endif
