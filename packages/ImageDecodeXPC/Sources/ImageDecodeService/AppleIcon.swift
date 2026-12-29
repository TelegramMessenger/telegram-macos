import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import ImageDecodeValidation
import PlatformServices
import TelegramRust

struct AppleIcon {
    static let type = "com.apple.icns"

    private enum Coding {
        case png(ImageDecodeFileHeader), packedARGB, packedRGB, plainRGB
    }

    private struct Picture {
        let width: Int
        let height: Int
        let coding: Coding
        let range: Range<Int>
        let isRetina: Bool

        init(side: Int, _ coding: Coding, _ range: Range<Int>) { (width, height, self.coding, self.range, isRetina) = (side, side, coding, range, false) }

        init(_ header: ImageDecodeFileHeader, _ range: Range<Int>, isRetina: Bool) {
            (width, height, coding, self.range, self.isRetina) = (header.width, header.height, .png(header), range, isRetina)
        }

        func precedes(_ other: Picture) -> Bool {
            (width * height, isRetina ? 1 : 0) > (other.width * other.height, other.isRetina ? 1 : 0)
        }
    }

    private static let png: Set = ["icp4", "icp5", "icp6", "ic04", "ic05", "ic07", "ic08", "ic09", "icsb", "sb24"]
    private static let retinaPNG: Set = ["ic10", "ic11", "ic12", "ic13", "ic14", "icsB", "SB24"]
    private static let argb = ["ic04": 16, "icp4": 16, "icsb": 18, "sb24": 24, "ic05": 32, "icp5": 32]
    private static let rgb = ["is32": 16, "icp4": 16, "il32": 32, "icp5": 32, "ih32": 48, "it32": 128]
    private static let byteMasks = ["s8mk": 16, "l8mk": 32, "h8mk": 48, "t8mk": 128]
    private static let bitMasks = ["ics#": 16, "ICN#": 32, "ich#": 48]
    private static let jpeg2000: [[UInt8]] = [[0, 0, 0, 0x0c, 0x6a, 0x50, 0x20, 0x20], [0xff, 0x4f, 0xff, 0x51]]

    private let data: Data
    private let pictures: [Picture]
    private let byteMasks: [Int: Range<Int>]
    private let bitMasks: [Int: Range<Int>]

    var frameCount: Int { pictures.count }

    init?(_ data: Data) {
        guard data.count >= 8 else { return nil }
        let size = data.dropFirst(4).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard size >= 8, size <= data.count else { return nil }
        var elements = 0, pictures: [Picture] = [], byteMasks: [Int: Range<Int>] = [:], bitMasks: [Int: Range<Int>] = [:]
        let isWhole = ImageDecodeIcns.readsElements(of: data.prefix(size)) { type, payload in
            elements += 1
            if let side = Self.byteMasks[type] {
                if payload.count == side * side, byteMasks[side] == nil { byteMasks[side] = payload }
            } else if let side = Self.bitMasks[type] {
                if payload.count == side * side / 4, bitMasks[side] == nil { bitMasks[side] = payload.suffix(side * side / 8) }
            } else if let picture = Self.picture(type, payload, in: data) {
                pictures.append(picture)
            }
            return elements <= ImageDecodeLimits.maximumFrames * 4 && pictures.count <= ImageDecodeLimits.maximumFrames
        }
        guard isWhole, ImageDecodeLimits.validFrameCount(pictures.count) else { return nil }
        self.data = data
        self.pictures = pictures.enumerated().sorted { $0.element.precedes($1.element) || !$1.element.precedes($0.element) && $0.offset < $1.offset }.map(\.element)
        self.byteMasks = byteMasks
        self.bitMasks = bitMasks
    }

    private static func picture(_ type: String, _ payload: Range<Int>, in data: Data) -> Picture? {
        let bytes = data[payload], isRetina = retinaPNG.contains(type)
        if isRetina || png.contains(type), let header = ImageDecodeFileHeader(bytes), header.kind == .png {
            return header.isAnimated || header.width * header.height > PictureDecoder.maximumPixels ? nil : Picture(header, payload, isRetina: isRetina)
        }
        if let side = argb[type], bytes.starts(with: "ARGB".utf8) {
            return payload.count >= 4 + packedMinimum(planes: 4, side: side) ? Picture(side: side, .packedARGB, payload.dropFirst(4)) : nil
        }
        guard let side = rgb[type], !jpeg2000.contains(where: bytes.starts) else { return nil }
        if payload.count == side * side * 4 { return Picture(side: side, .plainRGB, payload) }
        let zeros = type == "it32" ? 4 : 0
        guard payload.count >= zeros + packedMinimum(planes: 3, side: side), bytes.prefix(zeros).allSatisfy({ $0 == 0 }) else { return nil }
        return Picture(side: side, .packedRGB, payload.dropFirst(zeros))
    }

    private static func packedMinimum(planes: Int, side: Int) -> Int { planes * ((side * side + 129) / 130) * 2 }

    func size(of index: Int) -> (width: Int, height: Int)? {
        pictures.indices.contains(index) ? (pictures[index].width, pictures[index].height) : nil
    }

    func hasAlpha(at index: Int) -> Bool {
        guard pictures.indices.contains(index) else { return false }
        switch pictures[index].coding {
        case let .png(header): return header.hasAlpha
        case .packedARGB: return true
        case .packedRGB, .plainRGB: return byteMasks[pictures[index].width] != nil || bitMasks[pictures[index].width] != nil
        }
    }

    func decode(frame index: Int, maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), pictures.indices.contains(index) else { return nil }
        let picture = pictures[index], width = picture.width, height = picture.height
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        if case let .png(header) = picture.coding {
            let ratio = min(1, Double(maximum) / Double(max(width, height)))
            let outputBytes = (Int(Double(width) * ratio) + 16) * (Int(Double(height) * ratio) + 16) * 4
            try workingSet.reserve(width * height * 20 + picture.range.count * 2 + outputBytes)
            guard !isCancelled() else { return nil }
            var source = [UInt8](data[picture.range])
            header.hideBlocks(in: &source, exceptFirstEXIF: false)
            return PictureDecoder.decode(source, pixelCount: width * height, maximumSide: maximum)
        }
        try workingSet.reserve(data.count + width * height * 20 + maximum * maximum * 4)
        guard let pixels = pixels(of: picture, isCancelled: isCancelled) else { return nil }
        return PictureDecoder.picture(pixels, width: width, height: height, maximumSide: maximum)
    }

    private func pixels(of picture: Picture, isCancelled: () -> Bool) -> [UInt8]? {
        let count = picture.width * picture.height
        guard !isCancelled(), picture.range.count <= count * 8 else { return nil }
        let coding: UInt64
        var mask = byteMasks[picture.width] ?? bitMasks[picture.width]
        switch picture.coding {
        case .png: return nil
        case .plainRGB: coding = 0
        case .packedRGB: coding = 1
        case .packedARGB:
            coding = 2
            mask = nil
        }
        var input = Array(data[picture.range])
        let format = UInt64(input.count) << 8 | coding
        if let mask { input.append(contentsOf: data[mask]) }
        var pixels = [UInt8](repeating: 0, count: count * 4)
        guard telegram_images_icns_pixels(format, input, input.count, &pixels, pixels.count) == TELEGRAM_RUST_DONE, !isCancelled() else { return nil }
        return pixels
    }
}
