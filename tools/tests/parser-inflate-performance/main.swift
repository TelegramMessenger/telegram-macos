import Foundation
import Compression
import zlib

func milliseconds(_ count: Int, _ body: () -> Void) -> Double {
    let start = CFAbsoluteTimeGetCurrent()
    for _ in 0 ..< count { autoreleasepool(invoking: body) }
    return (CFAbsoluteTimeGetCurrent() - start) * 1000 / Double(count)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let wallpaper = try Data(contentsOf: root.appendingPathComponent("Resources/data/builtin-wallpaper-svg"))
let unzipped = TGGUnzipData(wallpaper, 8 * 1024 * 1024)!
func referenceGzip() -> Data {
    var stream = z_stream()
    precondition(inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK)
    defer { inflateEnd(&stream) }
    var output = Data(count: unzipped.count + 1)
    let status = wallpaper.withUnsafeBytes { source in
        output.withUnsafeMutableBytes { target -> Int32 in
            stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress!)
            stream.avail_in = uInt(source.count)
            stream.next_out = target.bindMemory(to: UInt8.self).baseAddress!
            stream.avail_out = uInt(target.count)
            return inflate(&stream, Z_FINISH)
        }
    }
    precondition(status == Z_STREAM_END)
    output.count = Int(stream.total_out)
    return output
}
let wallpaperHost = milliseconds(100) { precondition(TGGUnzipData(wallpaper, 8 * 1024 * 1024) == unzipped) }
let wallpaperNative = milliseconds(100) { precondition(referenceGzip() == unzipped) }
print("bundled_wallpaper output=\(unzipped.count) host_ms=\(wallpaperHost) native_ms=\(wallpaperNative)")

let rig = try Data(contentsOf: root.appendingPathComponent("tools/agent-harness/App/Duck/duck.rig.xz"))
let rigOutput = DuckRig.inflate(rig)!
func referenceRig() -> Data {
    var output = Data(count: rigOutput.count + 1)
    let count = output.withUnsafeMutableBytes { target in
        rig.withUnsafeBytes { source in
            compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, target.count, source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_LZMA)
        }
    }
    precondition(count == rigOutput.count)
    output.count = count
    return output
}
let rigHost = milliseconds(20) { precondition(DuckRig.inflate(rig) == rigOutput) }
let rigNative = milliseconds(20) { precondition(referenceRig() == rigOutput) }
print("bundled_duck output=\(rigOutput.count) host_ms=\(rigHost) native_ms=\(rigNative)")

let frame = Data((0 ..< 320 * 320 * 4).map { UInt8(truncatingIfNeeded: $0 / 64) })
var compressed = Data(count: frame.count)
let encoded = frame.withUnsafeBytes { source in
    compressed.withUnsafeMutableBytes { target in
        LottieFrameCodec.encode(source.bindMemory(to: UInt8.self).baseAddress!, frameSize: frame.count, into: target.bindMemory(to: UInt8.self).baseAddress!, scratch: nil)!
    }
}
var pixels = Data(count: frame.count)
let cacheHost = milliseconds(1000) {
    pixels.withUnsafeMutableBytes { target in
        encoded.withUnsafeBytes { source in
            precondition(LottieFrameCodec.decode(source, frameSize: frame.count, into: target.bindMemory(to: UInt8.self).baseAddress!, scratch: nil))
        }
    }
}
let cacheNative = milliseconds(1000) {
    pixels.withUnsafeMutableBytes { target in
        encoded.withUnsafeBytes { source in
            precondition(compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, frame.count, source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_LZFSE) == frame.count)
        }
    }
}
precondition(pixels == frame)
print("lottie_frame_cache output=\(frame.count) host_ms=\(cacheHost) native_ms=\(cacheNative)")
