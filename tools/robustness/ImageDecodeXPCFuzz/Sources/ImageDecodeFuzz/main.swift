import AppKit
import ImageIO
import FuzzDriver
import ImageDecodeNative
@testable import ImageDecodeXPC
@testable import ImageDecodeServer
@testable import ImageDecodeTransport

func uint16(_ bytes: Data, _ offset: Int) -> Int {
    guard offset + 2 <= bytes.count else { return 0 }
    return Int(bytes[bytes.startIndex + offset]) | Int(bytes[bytes.startIndex + offset + 1]) << 8
}

func properties(_ payload: Data) -> [String: Any]? {
    guard let object = try? PropertyListSerialization.propertyList(from: payload, options: [], format: nil) else { return nil }
    return object as? [String: Any]
}

let formats: [ImageDecodeFormat] = [.automatic, .webP, .svg, .svgNano, .svgPrepared, .svgSlots]

func target(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
    guard let pointer, count >= 4 else { return 0 }
    let header = UnsafeBufferPointer(start: pointer, count: count)
    let selector = Int(header[0]) % 8
    let formatIndex = Int(header[1])
    let side = max(1, Int(header[2]) * 16)
    let flags = Int(header[3])
    let payload = Data(header.dropFirst(4))
    autoreleasepool {
        switch selector {
        case 0, 1, 2:
            var options = ImageDecodeOptions(maxPixelSize: side, frameIndex: flags & 3, thumbnail: flags & 4 != 0, transform: flags & 8 != 0, incremental: flags & 16 != 0, probeOnly: flags & 32 != 0, format: selector == 1 ? .webP : formats[formatIndex % formats.count])
            if selector == 2 || flags & 64 != 0 { options.size = CGSize(width: side, height: side); options.scale = Double(1 + flags % 2) }
            options.opaque = flags & 128 != 0
            options.foregroundRGBA = [1, 0, 0, 1]
            options.backgroundRGBA = [0, 0, 1, 1]
            options.gifSession = formatIndex & 1 != 0
            options.webPSession = formatIndex & 2 != 0
            options.preserveSourceColorSpace = formatIndex & 4 != 0
            options.preserveSourceBitDepth = formatIndex & 8 != 0
            _ = ImageDecodeEngine.decode(payload, options: options)
        case 3:
            if let decoder = ImageDecodeWebP(data: payload) {
                _ = decoder.width; _ = decoder.height
                let frames = min(Int(decoder.frameCount), 3)
                for index in UInt(0) ..< UInt(frames) {
                    _ = decoder.frameDuration(at: index)
                    _ = decoder.createFrame(at: index)
                }
            }
        case 4:
            let length = uint16(payload, 0)
            guard length + 2 <= payload.count, let dictionary = properties(payload.subdata(in: payload.startIndex + 2 ..< payload.startIndex + 2 + length)) else { return }
            let image = payload.dropFirst(2 + length)
            if let options = DecodeOptions(dictionary as NSDictionary) { _ = ImageDecodeEngine.decode(Data(image), options: options) }
        case 5:
            guard let dictionary = properties(payload) else { return }
            _ = ImageDecodeLimits.filteredProperties(dictionary)
            _ = ImageDecodeLimits.filteredProperties(dictionary, skippingInvalidProperties: true)
            _ = ImageDecodeResult(surface: nil, metadata: dictionary as NSDictionary, expectsPixels: false)
        case 6:
            let length = uint16(payload, 0)
            guard length + 2 <= payload.count, let dictionary = properties(payload.subdata(in: payload.startIndex + 2 ..< payload.startIndex + 2 + length)) else { return }
            let pixels = Data(payload.dropFirst(2 + length))
            let named = flags & 1 != 0, display = flags & 2 != 0
            _ = ImageDecodeResult(surface: nil, pixels: pixels, metadata: dictionary as NSDictionary, maximumPixelSize: side, expectsPixels: true, displayColorSpace: display ? ImageDecodeColorSpace(CGColorSpace(name: CGColorSpace.sRGB)!) : nil, preserveSourceColorSpace: named, preserveSourceBitDepth: flags & 4 != 0)
        default:
            let length = uint16(payload, 0)
            guard length + 2 <= payload.count, let dictionary = properties(payload.subdata(in: payload.startIndex + 2 ..< payload.startIndex + 2 + length)) else { return }
            let width = max(1, Int(payload.last ?? 4) % 128), height = max(1, flags % 128)
            let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: ImageDecodeLimits.bytesPerRow(width: width), .pixelFormat: 0x42475241])
            _ = ImageDecodeResult(surface: surface, metadata: dictionary as NSDictionary, maximumPixelSize: side, expectsPixels: true, preserveSourceColorSpace: flags & 1 != 0)
        }
    }
    return 0
}

func emit(_ selector: UInt8, _ format: UInt8, _ side: UInt8, _ flags: UInt8, _ payload: Data, directory: String, name: String) {
    FileManager.default.createFile(atPath: directory + "/" + name, contents: Data([selector, format, side, flags]) + payload)
}

func plist(_ value: [String: Any]) -> Data {
    (try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)) ?? Data()
}

func makeSeeds(_ directory: String, assets: String) {
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    for name in (try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? [] {
        guard let data = FileManager.default.contents(atPath: assets + "/" + name) else { continue }
        let isSVG = name.hasSuffix(".svg")
        let isWebP = name.hasSuffix(".webp")
        emit(isWebP ? 1 : 0, UInt8(isSVG ? 2 : 0), 16, 4 | 8, data, directory: directory, name: "engine-" + name)
        if isWebP { emit(3, 0, 0, 0, data, directory: directory, name: "webp-" + name) }
        if isSVG { emit(2, 3, 4, 0, data, directory: directory, name: "svgnano-" + name) }
        let dictionary = ImageDecodeOptions(maxPixelSize: 64, format: isSVG ? .svg : (isWebP ? .webP : .automatic)).dictionary as? [String: Any] ?? [:]
        let encoded = plist(dictionary)
        emit(4, 0, 0, 0, Data([UInt8(encoded.count & 255), UInt8(encoded.count >> 8)]) + encoded + data, directory: directory, name: "options-" + name)
    }
    let metadata: [String: Any] = ["width": 4, "height": 4, "count": 1, "orientation": 1, "properties": ["PixelWidth": 4, "PixelHeight": 4, "{GIF}": ["DelayTime": 0.1, "Loop": [1, 2]]], "type": "public.png", "pixelWidth": 4, "pixelHeight": 4, "rowBytes": 16]
    let encoded = plist(metadata)
    emit(5, 0, 0, 0, encoded, directory: directory, name: "properties")
    emit(6, 0, 4, 0, Data([UInt8(encoded.count & 255), UInt8(encoded.count >> 8)]) + encoded + Data(repeating: 1, count: 64), directory: directory, name: "result-pixels")
    emit(7, 0, 4, 4, Data([UInt8(encoded.count & 255), UInt8(encoded.count >> 8)]) + encoded + Data([4]), directory: directory, name: "result-surface")
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--make-seeds"), index + 2 < arguments.count {
    makeSeeds(arguments[index + 1], assets: arguments[index + 2])
    exit(0)
}

var cArguments: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
exit(FuzzMain(Int32(arguments.count), &cArguments, { pointer, count in target(pointer, count) }))
