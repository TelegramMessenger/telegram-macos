import DocumentRecords
import Foundation

public struct DocumentRasterFrame {
    public static let maximumReplyBytes = DocumentLimits.maximumPixelBytes + DocumentLimits.maximumTextUnits * 4 + 1024
    public static let displayColor = Int(UInt32.max)
    private static let magic = Data([68, 79, 67, 82, 65, 83, 84, 1])
    private static let headerSize = 28
    private static let profileSize = 32

    public let metadata: DocumentPDFMetadata
    public let bits: Int
    public let pixelBits: Int
    public let info: UInt32
    public let color: Int
    public let profile: Data
    public let width: Int
    public let height: Int
    public let pixelOffset: Int

    public var row: Int { width * pixelBits / 8 }
    public var pixelCount: Int { row * height }

    private init?(_ data: Data, colorSpaces: Int) {
        guard data.count >= Self.headerSize, data.count <= Self.maximumReplyBytes, data.starts(with: Self.magic) else { return nil }
        var reader = DocumentWireReader(data: data)
        guard let length = try? reader.integer(), let bits = try? reader.integer(), let pixelBits = try? reader.integer(),
              let info = try? reader.integer(), let color = try? reader.integer(),
              color < colorSpaces || color == Self.displayColor, Self.validFormat(bits: bits, pixelBits: pixelBits, info: UInt32(info)) else { return nil }
        let metadataOffset = Self.headerSize + (color == Self.displayColor ? Self.profileSize : 0)
        guard metadataOffset <= data.count, length <= data.count - metadataOffset,
              let metadata = DocumentPDFWire.decode(data.dropFirst(metadataOffset).prefix(length)), let size = metadata.rasterSize,
              size.width * pixelBits / 8 <= DocumentLimits.maximumPixelBytes / size.height else { return nil }
        self.metadata = metadata
        self.bits = bits
        self.pixelBits = pixelBits
        self.info = UInt32(info)
        self.color = color
        profile = data.prefix(metadataOffset).dropFirst(Self.headerSize)
        width = size.width
        height = size.height
        pixelOffset = metadataOffset + length
    }

    public static func validFormat(bits: Int, pixelBits: Int, info: UInt32) -> Bool {
        bits == 8 && pixelBits == 32 && [0x2002, 0x4001, 1].contains(info) || bits == 16 && pixelBits == 64 && info == 0x1101
    }

    public static func header(_ data: Data, colorSpaces: Int) -> DocumentRasterFrame? {
        guard let frame = DocumentRasterFrame(data, colorSpaces: colorSpaces), data.count == frame.pixelOffset else { return nil }
        return frame
    }

    public static func encode(metadata: DocumentPDFMetadata, bits: Int, pixelBits: Int, info: UInt32, color: Int, profile: Data) -> Data? {
        guard validFormat(bits: bits, pixelBits: pixelBits, info: info), profile.count == (color == displayColor ? profileSize : 0),
              let size = metadata.rasterSize, size.width * pixelBits / 8 <= DocumentLimits.maximumPixelBytes / size.height,
              let encoded = DocumentPDFWire.encode(metadata) else { return nil }
        var writer = DocumentWireWriter(magic: magic)
        for value in [encoded.count, bits, pixelBits, Int(info), color] {
            writer.integer(value)
        }
        writer.data.append(profile)
        writer.data.append(encoded)
        return writer.data
    }
}

public enum DocumentNaturalFrame {
    public static func encode(_ metadata: DocumentPDFMetadata) -> Data? {
        guard metadata.rasterSize != nil, let header = DocumentPDFWire.encode(metadata) else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 4 + header.count))
        writer.content(header)
        return writer.data
    }

    public static func decode(_ data: Data) -> (metadata: DocumentPDFMetadata, width: Int, height: Int, pixelOffset: Int)? {
        guard data.count <= DocumentRasterFrame.maximumReplyBytes else { return nil }
        var reader = DocumentWireReader(data: data, offset: 0)
        guard let header = try? reader.content(limit: DocumentRasterFrame.maximumReplyBytes), let metadata = DocumentPDFWire.decode(header),
              let size = metadata.rasterSize, data.count - reader.offset == size.width * size.height * 4 else { return nil }
        return (metadata, size.width, size.height, reader.offset)
    }
}

extension DocumentPDFMetadata {
    var rasterSize: (width: Int, height: Int)? {
        guard isValid, renderedSize.width.rounded() == renderedSize.width, renderedSize.height.rounded() == renderedSize.height else { return nil }
        return (Int(renderedSize.width), Int(renderedSize.height))
    }
}
