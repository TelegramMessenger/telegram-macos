import Foundation
import ImageDecodeCore
import ImageDecodeValidation
import LoomMediaNative
import PlatformServices
import TelegramRust

final class AnimatedPicture: ImageDecodeSessionSource {
    let lock = NSLock()
    var retention: [ImageDecodeServiceAdmission.Ticket] = []
    private(set) var durations: [Double]
    private let header: ImageDecodeFileHeader
    private var media: UInt64 = 0
    var opening: ImageDecodeWorkingSet?

    init?(_ data: Data, header parsed: ImageDecodeFileHeader? = nil) throws {
        guard let header = parsed ?? ImageDecodeFileHeader(data), header.isAnimated, header.animationOverhead >= 0, ImageDecodeLimits.validOutput(width: header.width, height: header.height) else { return nil }
        self.header = header
        durations = header.frameDurations
        guard header.kind == .gif else {
            if data.count < header.end { return nil }
            return
        }
        let opening = ImageDecodeWorkingSet()
        try opening.reserve(data.count * 2 + header.animationOverhead)
        self.opening = opening
        let count = open([UInt8](data))
        guard ImageDecodeLimits.validFrameCount(count) else { return nil }
        let starts = (0 ... count).map { loom_animation_start(media, UInt32($0)) }
        durations = zip(starts.dropFirst(), starts).map { (($0 - $1) * 1_000_000).rounded() / 1_000_000 }
    }

    deinit { loom_animation_close(media) }

    var webPFrameCount: Int? { header.kind == .webP ? durations.count : nil }
    private var pixelCount: Int { header.width * header.height }
    var isNew: Bool { media == 0 || opening != nil }
    var drawingBytes: Int { pixelCount * 12 }

    func neededBytes(inputBytes: Int, probeOnly: Bool) -> Int {
        (media == 0 ? inputBytes * 2 + header.animationOverhead : 0) + (probeOnly && !isNew ? 0 : drawingBytes)
    }

    private func retainedBytes(_ input: Int, maximumSide: Int = 0) -> Int? {
        var fields = SIMD8<Int64>(
            Int64(header.width), Int64(header.height), Int64(durations.count), header.kind == .webP ? 1 : 0,
            Int64(input), Int64(header.animationOverhead), Int64(ImageDecodeWorkingSet.maximumBytes), Int64(maximumSide)
        )
        var bytes: Int64 = 0
        guard telegram_image_wire_decode_reply(4, &fields, 64, &bytes, 8) == TELEGRAM_RUST_DONE else { return nil }
        return Int(bytes)
    }

    func shape(isWebP: Bool, inputBytes: Int) -> ImageDecodeSessionShape? {
        guard isWebP == (header.kind == .webP), let bytes = retainedBytes(inputBytes) else { return nil }
        return ImageDecodeSessionShape(width: header.width, height: header.height, retainedBytes: bytes)
    }

    func canConvert(inputBytes: Int, maximumSide: Int) -> Bool {
        retainedBytes(inputBytes, maximumSide: maximumSide) != nil
    }

    func frame(_ index: Int, of data: Data, maximumSide: Int) -> PlatformImage? {
        if media == 0 {
            var source = [UInt8](data)
            header.hideBlocks(in: &source, exceptFirstEXIF: false)
            guard open(source) == durations.count else {
                loom_animation_close(media)
                media = 0
                return nil
            }
        }
        var pixels = [UInt8](repeating: 0, count: header.width * header.height * 4)
        guard loom_animation_read(media, UInt32(index), &pixels, pixels.count) else { return nil }
        return PictureDecoder.picture(pixels, width: header.width, height: header.height, maximumSide: maximumSide)
    }

    private func open(_ source: [UInt8]) -> Int {
        var count: UInt32 = 0
        media = loom_animation_open(source, source.count, &count)
        return Int(count)
    }
}
