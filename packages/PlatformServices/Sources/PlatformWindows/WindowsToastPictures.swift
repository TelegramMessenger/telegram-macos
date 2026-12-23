import Foundation
import PlatformServices

final class WindowsToastPictures {
    private static let side = 96

    private let folder: URL

    init(folder: URL?) {
        self.folder = folder ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("\(ProcessInfo.processInfo.processName) notifications", isDirectory: true)
    }

    func save(_ image: PlatformImage, name: String) -> URL? {
        let file = folder.appendingPathComponent(name).appendingPathExtension("png")
        guard WindowsToast.source(file) != nil, let picture = Self.png(image) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try picture.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }

    func remove(_ file: URL?) {
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    func removeAll() { try? FileManager.default.removeItem(at: folder) }

    private static func png(_ image: PlatformImage) -> Data? {
        guard image.width > 0, image.height > 0 else { return nil }
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let pixels = image.pixels(width: width, height: height, colorSpace: .sRGB) ?? image.pixels(width: width, height: height),
              pixels.premultipliedRGBA.count == width * height * 4 else { return nil }
        return PNGFile.encode(width: width, height: height, premultipliedRGBA: [UInt8](pixels.premultipliedRGBA))
    }
}

private enum PNGFile {
    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let storedLimit = 65_535
    private static let checksums: [UInt32] = (0 ..< 256).map { index in
        (0 ..< 8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func encode(width: Int, height: Int, premultipliedRGBA pixels: [UInt8]) -> Data {
        var rows: [UInt8] = []
        rows.reserveCapacity((width * 4 + 1) * height)
        for start in stride(from: 0, to: pixels.count, by: 4) {
            if start % (width * 4) == 0 { rows.append(0) }
            let alpha = Int(pixels[start + 3])
            for channel in start ..< start + 3 {
                rows.append(alpha == 0 ? 0 : UInt8(min(255, (Int(pixels[channel]) * 255 + alpha / 2) / alpha)))
            }
            rows.append(UInt8(alpha))
        }
        let header = bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + [8, 6, 0, 0, 0]
        return Data(signature + chunk("IHDR", header) + chunk("IDAT", stored(rows)) + chunk("IEND", []))
    }

    private static func chunk(_ name: String, _ content: [UInt8]) -> [UInt8] {
        let body = Array(name.utf8) + content
        let checksum = ~body.reduce(UInt32.max) { value, byte in checksums[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8) }
        return bigEndian(UInt32(content.count)) + body + bigEndian(checksum)
    }

    private static func stored(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = [0x78, 0x01]
        for start in stride(from: 0, to: bytes.count, by: storedLimit) {
            let end = min(start + storedLimit, bytes.count), length = UInt16(end - start)
            result += [end == bytes.count ? 1 : 0, UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8(~length >> 8)]
            result += bytes[start ..< end]
        }
        let (low, high) = bytes.reduce((UInt32(1), UInt32(0))) { sums, byte in
            let low = (sums.0 + UInt32(byte)) % 65_521
            return (low, (sums.1 + low) % 65_521)
        }
        return result + bigEndian(high << 16 | low)
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }
}
