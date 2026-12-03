import AppKit

public enum DocumentNaturalWire {
    static let maximumReplyBytes = DocumentLimits.maximumPixelBytes + DocumentLimits.maximumTextUnits * 4 + 1024
    private static let failureMagic = Data([68, 79, 67, 70, 65, 73, 76, 0])

    public static func failure(_ stage: String) -> Data {
        failureMagic + Data(stage.utf8.prefix(128))
    }

    public static func diagnostic(_ data: Data) -> String? {
        guard data.count > failureMagic.count, data.count <= failureMagic.count + 128, data.starts(with: failureMagic) else { return nil }
        return String(data: data.dropFirst(failureMagic.count), encoding: .utf8)
    }

    public static func encode(metadata: DocumentPDFMetadata, pixels: Data) -> Data? {
        guard metadata.isValid, pixels.count == Int(metadata.renderedSize.width) * Int(metadata.renderedSize.height) * 4 else { return nil }
        return encode(metadata: metadata) { target in
            guard pixels.count == target.count else { return false }
            _ = pixels.copyBytes(to: target.bindMemory(to: UInt8.self))
            return true
        }
    }

    public static func encode(metadata: DocumentPDFMetadata, initializePixels: (UnsafeMutableRawBufferPointer) -> Bool) -> Data? {
        guard metadata.isValid, metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height,
              let header = DocumentPDFWire.encode(metadata) else { return nil }
        let count = Int(metadata.renderedSize.width) * Int(metadata.renderedSize.height) * 4
        guard count <= DocumentLimits.maximumPixelBytes else { return nil }
        var length = UInt32(header.count).littleEndian
        let offset = 4 + header.count
        var result = Data(count: offset + count)
        let initialized = result.withUnsafeMutableBytes { bytes in
            withUnsafeBytes(of: &length) { bytes.copyBytes(from: $0) }
            _ = header.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: bytes[4 ..< offset]).bindMemory(to: UInt8.self))
            return initializePixels(UnsafeMutableRawBufferPointer(rebasing: bytes[offset...]))
        }
        return initialized ? result : nil
    }

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        if data.starts(with: DocumentReceivedPDFWire.magic) { return DocumentReceivedPDFWire.decode(data) }
        guard data.count >= 4, data.count <= maximumReplyBytes else { return nil }
        let length = Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
        guard length <= data.count - 4, let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + 4 ..< data.startIndex + 4 + length)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return nil }
        let width = Int(metadata.renderedSize.width), height = Int(metadata.renderedSize.height)
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: width * 4), data.count - 4 - length == width * height * 4 else { return nil }
        let storage = data as NSData
        let owner = Unmanaged.passRetained(storage)
        guard let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: storage.bytes.advanced(by: 4 + length), size: width * height * 4, releaseData: { info, _, _ in
            if let info { Unmanaged<NSData>.fromOpaque(info).release() }
        }) else { owner.release(); return nil }
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, text: metadata.text, pageCount: metadata.pageCount, pageSize: metadata.pageSize)
    }
}
