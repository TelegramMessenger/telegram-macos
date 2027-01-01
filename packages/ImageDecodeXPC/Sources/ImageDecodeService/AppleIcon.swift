import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import ImageDecodeValidation
import PlatformServices
import TelegramRust

struct AppleIcon {
    static let type = "com.apple.icns"

    struct Picture {
        fileprivate enum Coding: Int { case plainRGB, packedRGB, packedARGB, png }

        let width: Int
        let height: Int
        let hasAlpha: Bool
        fileprivate let coding: Coding
        fileprivate let payload: Range<Int>
        fileprivate let mask: Range<Int>

        init?(_ words: [Int], in data: Data) {
            guard let coding = Coding(rawValue: words[2] & 0xff), words[0] > 0, words[1] > 0,
                  0 <= words[3], words[3] <= words[4], words[4] <= data.count, 0 <= words[5], words[5] <= words[6], words[6] <= data.count else { return nil }
            let base = data.startIndex
            (width, height, hasAlpha, self.coding) = (words[0], words[1], words[2] >> 8 != 0, coding)
            (payload, mask) = (base + words[3] ..< base + words[4], base + words[5] ..< base + words[6])
        }
    }

    private let data: Data
    let pictures: [Picture]

    init?(_ data: Data) {
        let input = Array(data)
        guard let answer = telegram_images_icns_elements(UInt64(PictureDecoder.maximumPixels), input, input.count).bytes, let pictures = Self.pictures(answer, in: data) else { return nil }
        (self.data, self.pictures) = (data, pictures)
    }

    static func pictures(_ answer: [UInt8], in data: Data) -> [Picture]? {
        guard !answer.isEmpty, answer.count % 56 == 0 else { return nil }
        let pictures = stride(from: 0, to: answer.count, by: 56).compactMap { start in
            Picture((0 ..< 7).map { ImageDecodeBytes.i64(answer, start + $0 * 8) }, in: data)
        }
        return pictures.count * 56 == answer.count ? pictures : nil
    }

    func decode(_ picture: Picture, maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        let width = picture.width, height = picture.height
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        if picture.coding == .png {
            let ratio = min(1, Double(maximum) / Double(max(width, height)))
            let outputBytes = (Int(Double(width) * ratio) + 16) * (Int(Double(height) * ratio) + 16) * 4
            try workingSet.reserve(width * height * 20 + picture.payload.count * 2 + outputBytes)
            guard !isCancelled(), let header = ImageDecodeFileHeader(data[picture.payload]) else { return nil }
            var source = [UInt8](data[picture.payload])
            header.hideBlocks(in: &source, exceptFirstEXIF: false)
            return PictureDecoder.decode(source, pixelCount: width * height, maximumSide: maximum)
        }
        try workingSet.reserve(data.count + width * height * 20 + maximum * maximum * 4)
        guard let pixels = pixels(of: picture, isCancelled: isCancelled) else { return nil }
        return PictureDecoder.picture(pixels, width: width, height: height, maximumSide: maximum)
    }

    private func pixels(of picture: Picture, isCancelled: () -> Bool) -> [UInt8]? {
        let count = picture.width * picture.height
        guard !isCancelled(), picture.payload.count <= count * 8 else { return nil }
        let input = Array(data[picture.payload]) + data[picture.mask]
        let format = UInt64(picture.payload.count) << 8 | UInt64(picture.coding.rawValue)
        var pixels = [UInt8](repeating: 0, count: count * 4)
        guard telegram_images_icns_pixels(format, input, input.count, &pixels, pixels.count) == TELEGRAM_RUST_DONE, !isCancelled() else { return nil }
        return pixels
    }
}
