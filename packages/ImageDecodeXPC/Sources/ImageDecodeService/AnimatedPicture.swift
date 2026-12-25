import Foundation
import ImageDecodeCore
import ImageDecodeValidation
import LoomMediaNative
import PlatformServices

final class AnimatedPicture: ImageDecodeSessionSource {
    private static let maximumKeptFrames = 600, maximumKeptBytes = 256 * 1024 * 1024, maximumGIFFrameBytes = 32 * 1024 * 1024, maximumSeconds = 300.0
    let lock = NSLock()
    var retention: [ImageDecodeServiceAdmission.Ticket] = []
    private(set) var durations: [Double]
    private let header: ImageDecodeFileHeader
    private var media: UInt64 = 0
    var opening: ImageDecodeWorkingSet?

    init?(_ data: Data) throws {
        guard let header = ImageDecodeFileHeader(data), header.isAnimated, ImageDecodeLimits.validOutput(width: header.width, height: header.height) else { return nil }
        self.header = header
        durations = header.frameDurations
        guard header.kind == .gif else {
            if data.count < header.end { return nil }
            return
        }
        let opening = ImageDecodeWorkingSet()
        try opening.reserve(openingBytes(data.count))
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
        (media == 0 ? openingBytes(inputBytes) : 0) + (probeOnly && !isNew ? 0 : drawingBytes)
    }

    private func openingBytes(_ inputBytes: Int) -> Int {
        inputBytes * 2 + (header.kind == .gif ? pixelCount * 4 + Self.maximumGIFFrameBytes : max(pixelCount * 20, min(header.largestFrameBytes * 200, PictureDecoder.maximumPixels * 20)))
    }

    func shape(isWebP: Bool, inputBytes: Int) -> ImageDecodeSessionShape? {
        let frameBytes = pixelCount * 4 * durations.count, isKept = durations.count <= Self.maximumKeptFrames && frameBytes <= Self.maximumKeptBytes
        guard isWebP == (header.kind == .webP), !isWebP || (isKept && !durations.isEmpty && playingTime <= Self.maximumSeconds) else { return nil }
        let bytes = 65536 + inputBytes * 2 + pixelCount * 8 + (isWebP ? 0 : Self.maximumGIFFrameBytes) + (isKept ? pixelCount * 8 + frameBytes : 0)
        guard inputBytes + 65536 + openingBytes(inputBytes) + bytes + drawingBytes <= ImageDecodeWorkingSet.maximumBytes else { return nil }
        return ImageDecodeSessionShape(width: header.width, height: header.height, retainedBytes: bytes)
    }

    func canConvert(inputBytes: Int, maximumSide: Int) -> Bool {
        guard let shape = shape(isWebP: header.kind == .webP, inputBytes: inputBytes) else { return false }
        let ratio = min(1, Double(maximumSide) / Double(max(header.width, header.height)))
        return inputBytes + 65536 + shape.retainedBytes + drawingBytes + Int(Double(pixelCount) * ratio * ratio) * 16 <= ImageDecodeWorkingSet.maximumBytes
    }

    private var playingTime: Double { durations.reduce(0) { $0 + ($1 < 0.011 ? 0.1 : $1) } }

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
        return PictureDecoder.picture(Data(pixels), width: header.width, height: header.height, maximumSide: maximumSide)
    }

    private func open(_ source: [UInt8]) -> Int {
        var count: UInt32 = 0
        media = loom_animation_open(source, source.count, &count)
        return Int(count)
    }
}
