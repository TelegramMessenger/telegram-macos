import BoundedInflate
import Foundation
import ImageDecodeValidation
import TelegramRust

public protocol RowPicture {
    var width: Int { get }
    var height: Int { get }
    var orientation: Int { get }
    var hasAlpha: Bool { get }
    var bufferBytes: Int { get }
    var correctedSize: (width: Double, height: Double)? { get }
}

public extension RowPicture {
    var correctedSize: (width: Double, height: Double)? { nil }
}

private struct Picture {
    let needsDecoder: Bool
    let source: [UInt8]
    let key: UInt64
    let width: Int
    let height: Int
    let orientation: Int
    let pageCount: Int
    let hasAlpha: Bool
    let bufferBytes: Int
    let correctedSize: (width: Double, height: Double)?

    init?(_ bytes: [UInt8], key: UInt64) {
        var header = [UInt8](repeating: 0, count: 65)
        guard telegram_tiff_info(key, bytes, bytes.count, &header, 65) == TELEGRAM_RUST_DONE else { return nil }
        func word(_ index: Int) -> UInt64 {
            let start = 8 * index
            return header[start ..< start + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        guard let width = Int(exactly: word(0)), let height = Int(exactly: word(1)),
              let orientation = Int(exactly: word(2)), let count = Int(exactly: word(3)),
              let bufferBytes = Int(exactly: word(5)), ImageDecodeLimits.validSource(width: width, height: height) else { return nil }
        self.needsDecoder = header[64] != 0
        self.source = bytes
        self.key = key
        self.width = width
        self.height = height
        self.orientation = orientation
        self.pageCount = count
        self.hasAlpha = word(4) != 0
        self.bufferBytes = bufferBytes
        let x = Double(bitPattern: word(6)), y = Double(bitPattern: word(7))
        self.correctedSize = x > 0 && y > 0 ? (x, y) : nil
    }

    func draw(_ width: Int, _ height: Int, _ turned: Bool, _ isCancelled: () -> Bool,
              _ jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> (pixels: [UInt8], opaque: Bool)? {
        guard ImageDecodeLimits.validSource(width: width, height: height),
              width * height <= ImageDecodeLimits.maximumOutputBytes / 4, !isCancelled() else { return nil }
        let options = key << 33 | (turned ? 1 << 32 : 0) | UInt64(height - 1) << 16 | UInt64(width - 1)
        let background = needsDecoder || source.count > 262144 || self.width * self.height > 65536 || width * height > 65536
        guard let job = telegram_tiff_open(options, [background ? 1 : 0], 1).object else { return nil }
        let group = DispatchGroup()
        defer {
            _ = loom_bridge_free(job)
            group.wait()
        }
        let render = { [source] in
            var ignored: UInt8 = 0
            _ = telegram_tiff_draw(job, source, source.count, &ignored, 0)
        }
        if background {
            DispatchQueue.global().async(group: group) { render() }
        } else {
            render()
        }
        while !isCancelled(), let event = telegram_tiff_next(job, [], 0).bytes {
            if event.isEmpty { continue }
            if event.count == 1 {
                guard !isCancelled(), let pixels = telegram_tiff_pixels(job, [], 0).bytes,
                      pixels.count == width * height * 4, !isCancelled() else { return nil }
                return (pixels, event[0] != 0)
            }
            guard event.count >= 13 else { return nil }
            let first = event[1 ... 4].reversed().reduce(0) { $0 << 8 | Int($1) }
            let second = event[5 ... 8].reversed().reduce(0) { $0 << 8 | Int($1) }
            let limit = event[9 ... 12].reversed().reduce(0) { $0 << 8 | Int($1) }
            let decoded: [UInt8]
            switch event[0] {
            case 1:
                guard ImageDecodeLimits.validSource(width: first, height: second) else { return nil }
                decoded = jpeg(Array(event.dropFirst(13)), first, second) ?? []
            case 2, 3:
                let partial = event[0] == 2
                decoded = BoundedInflate.decompress(event, in: 13 ..< event.count, format: partial ? .raw : .zlib,
                                                    maximumOutputSize: limit, allowsTrailingBytes: partial, keepsPartialOutput: partial) ?? []
            default:
                return nil
            }
            var ignored: UInt8 = 0
            guard telegram_tiff_reply(job, decoded, min(limit, decoded.count), &ignored, 0) == TELEGRAM_RUST_DONE else { return nil }
        }
        return nil
    }
}

public struct TIFFPicture: RowPicture {
    private let picture: Picture
    public var width: Int { picture.width }
    public var height: Int { picture.height }
    public var orientation: Int { picture.orientation }
    public var pageCount: Int { picture.pageCount }
    public var hasAlpha: Bool { picture.hasAlpha }
    public var bufferBytes: Int { picture.bufferBytes }
    public var correctedSize: (width: Double, height: Double)? { picture.correctedSize }

    public static func matches(_ data: Data) -> Bool {
        data.starts(with: [0x49, 0x49, 42, 0]) || data.starts(with: [0x4d, 0x4d, 0, 42]) ||
        data.starts(with: [0x49, 0x49, 43, 0, 8, 0, 0, 0]) || data.starts(with: [0x4d, 0x4d, 0, 43, 0, 8, 0, 0])
    }

    public init?(_ bytes: [UInt8], page: Int) {
        guard (0 ..< ImageDecodeLimits.maximumFrames).contains(page), let picture = Picture(bytes, key: UInt64(page)) else { return nil }
        self.picture = picture
    }

    public func premultipliedBGRA(width: Int, height: Int, isTurned: Bool, isCancelled: () -> Bool, jpeg: ([UInt8], Int, Int) -> [UInt8]?) -> [UInt8]? {
        picture.draw(width, height, isTurned, isCancelled, jpeg)?.pixels
    }
}

public struct PhotoshopPicture: RowPicture {
    public static let type = "com.adobe.photoshop-image"
    private let picture: Picture
    public var width: Int { picture.width }
    public var height: Int { picture.height }
    public var orientation: Int { picture.orientation }
    public var hasAlpha: Bool { picture.hasAlpha }
    public var bufferBytes: Int { picture.bufferBytes }

    public static func matches(_ data: Data) -> Bool { data.starts(with: [0x38, 0x42, 0x50, 0x53, 0, 1]) }

    public init?(_ bytes: [UInt8]) {
        guard let picture = Picture(bytes, key: 4096) else { return nil }
        self.picture = picture
    }

    public func premultipliedBGRA(width: Int, height: Int, isTurned: Bool, isCancelled: () -> Bool) -> [UInt8]? {
        picture.draw(width, height, isTurned, isCancelled, { _, _, _ in nil })?.pixels
    }
}

public struct WindowsBitmap {
    public static let type = "com.microsoft.bmp"
    private let picture: Picture
    public var width: Int { picture.width }
    public var height: Int { picture.height }
    public var hasAlpha: Bool { picture.hasAlpha }
    public var bufferBytes: Int { picture.bufferBytes }

    public static func matches(_ data: Data) -> Bool { data.starts(with: [0x42, 0x4d]) }

    public init?(_ data: Data) { self.init([UInt8](data)) }

    public init?(_ bytes: [UInt8]) {
        guard let picture = Picture(bytes, key: 4097) else { return nil }
        self.picture = picture
    }

    public func premultipliedBGRA(width: Int, height: Int, isCancelled: () -> Bool) -> (pixels: [UInt8], opaque: Bool)? {
        picture.draw(width, height, false, isCancelled, { _, _, _ in nil })
    }
}
