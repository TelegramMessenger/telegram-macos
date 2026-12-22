import DocumentRecords
import Foundation

public struct DocumentRasterFrame {
    public static let maximumReplyBytes = DocumentLimits.maximumPixelBytes + DocumentLimits.maximumTextUnits * 4 + 1024
    public static let displayColor = Int(UInt32.max)
    private static let magic = Data([68, 79, 67, 82, 65, 83, 84, 1])
    private static let mappedMagic = Data([68, 79, 67, 82, 65, 83, 84, 2])
    private static let bufferMagic = Data([68, 79, 67, 82, 65, 83, 84, 3])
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
        guard data.count >= Self.headerSize, data.count <= Self.maximumReplyBytes, Self.isReply(data) else { return nil }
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

    public static func isReply(_ data: Data) -> Bool {
        data.starts(with: magic)
    }

    public static func reply(_ data: Data, colorSpaces: Int) -> DocumentRasterFrame? {
        guard let frame = DocumentRasterFrame(data, colorSpaces: colorSpaces), data.count - frame.pixelOffset == frame.pixelCount else { return nil }
        return frame
    }

    public static func header(_ data: Data, colorSpaces: Int) -> DocumentRasterFrame? {
        guard let frame = DocumentRasterFrame(data, colorSpaces: colorSpaces), data.count == frame.pixelOffset else { return nil }
        return frame
    }

    public static func split(_ data: Data, colorSpaces: Int, pixels: Int, page: Int) -> (frame: DocumentRasterFrame, offset: Int)? {
        guard data.starts(with: mappedMagic) else {
            guard let frame = header(data, colorSpaces: colorSpaces), frame.pixelCount == pixels else { return nil }
            return (frame, 0)
        }
        var reader = DocumentWireReader(data: data)
        guard data.count <= maximumReplyBytes, let offset = try? reader.integer(), let frame = header(data.dropFirst(12), colorSpaces: colorSpaces),
              DocumentPixelMapping.isValid(length: pixels, offset: offset, count: frame.pixelCount, page: page) else { return nil }
        return (frame, offset)
    }

    public static func buffered(_ data: Data, colorSpaces: Int, capacity: Int) -> DocumentRasterFrame? {
        guard data.starts(with: bufferMagic), let frame = header(data.dropFirst(bufferMagic.count), colorSpaces: colorSpaces), frame.pixelCount <= capacity else { return nil }
        return frame
    }

    public static func encode(metadata: DocumentPDFMetadata, bits: Int, pixelBits: Int, info: UInt32, color: Int, profile: Data) -> Data? {
        guard validFormat(bits: bits, pixelBits: pixelBits, info: info), profile.count == (color == displayColor ? profileSize : 0),
              let size = metadata.rasterSize, size.width * pixelBits / 8 <= DocumentLimits.maximumPixelBytes / size.height,
              let encoded = DocumentPDFWire.encode(metadata) else { return nil }
        var writer = DocumentWireWriter(data: magic)
        for value in [encoded.count, bits, pixelBits, Int(info), color] {
            writer.integer(value)
        }
        writer.data.append(profile)
        writer.data.append(encoded)
        return writer.data
    }

    public static func encodeMapped(_ header: Data, offset: Int) -> Data {
        var writer = DocumentWireWriter(data: mappedMagic)
        writer.integer(offset)
        writer.data.append(header)
        return writer.data
    }

    public static func encodeBuffered(_ header: Data) -> Data {
        bufferMagic + header
    }
}

public enum DocumentNaturalFrame {
    private static let failureMagic = Data([68, 79, 67, 70, 65, 73, 76, 0])

    public static func failure(_ stage: String) -> Data {
        failureMagic + Data(stage.utf8.prefix(128))
    }

    public static func diagnostic(_ data: Data) -> String? {
        guard data.count > failureMagic.count, data.count <= failureMagic.count + 128, data.starts(with: failureMagic) else { return nil }
        return String(data: data.dropFirst(failureMagic.count), encoding: .utf8)
    }

    public static func encode(_ metadata: DocumentPDFMetadata) -> Data? {
        guard metadata.rasterSize != nil, let header = DocumentPDFWire.encode(metadata) else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 4 + header.count))
        writer.content(header)
        return writer.data
    }

    public static func encode(_ metadata: DocumentPDFMetadata, pixels: Data) -> Data? {
        guard let size = metadata.rasterSize, pixels.count == size.width * size.height * 4 else { return nil }
        return encode(metadata).map { $0 + pixels }
    }

    public static func decode(_ data: Data, page: Int = 0) -> (metadata: DocumentPDFMetadata, width: Int, height: Int, pixelOffset: Int)? {
        guard data.count <= DocumentRasterFrame.maximumReplyBytes else { return nil }
        var reader = DocumentWireReader(data: data, offset: 0)
        guard let header = try? reader.content(limit: DocumentRasterFrame.maximumReplyBytes), let metadata = DocumentPDFWire.decode(header), page < metadata.pageCount,
              let size = metadata.rasterSize, data.count - reader.offset == size.width * size.height * 4 else { return nil }
        return (metadata, size.width, size.height, reader.offset)
    }
}

public enum DocumentSubjectFrame {
    private static let maximumMetadataBytes = 1024

    public static func encode(_ subject: DocumentSubject, pixels: Data) -> Data? {
        guard subject.isValid, pixels.count == subject.width * subject.height * 4, let metadata = DocumentRecordWire.encode(subject), metadata.count <= maximumMetadataBytes else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 4 + metadata.count + pixels.count))
        writer.content(metadata)
        writer.data.append(pixels)
        return writer.data
    }

    public static func decode(_ data: Data) -> (subject: DocumentSubject, pixels: Data)? {
        var reader = DocumentWireReader(data: data, offset: 0)
        guard let metadata = try? reader.content(limit: maximumMetadataBytes), let subject = DocumentRecordWire.decode(DocumentSubject.self, data: metadata), subject.isValid,
              data.count - reader.offset == subject.width * subject.height * 4 else { return nil }
        return (subject, data.dropFirst(reader.offset))
    }
}

public enum DocumentPixelMapping {
    public static func isValid(length: Int, offset: Int, count: Int, page: Int) -> Bool {
        offset >= 0 && offset < page && count > 0 && count <= DocumentLimits.maximumPixelBytes && length == (offset + count + page - 1) & ~(page - 1)
    }

    public static func isValid(length: Int, offset: Int, width: Int, height: Int, bytesPerRow: Int, page: Int) -> Bool {
        DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow) && bytesPerRow == width * 4 && isValid(length: length, offset: offset, count: bytesPerRow * height, page: page)
    }
}

extension DocumentPDFMetadata {
    var rasterSize: (width: Int, height: Int)? {
        guard isValid, renderedSize.width.rounded() == renderedSize.width, renderedSize.height.rounded() == renderedSize.height else { return nil }
        return (Int(renderedSize.width), Int(renderedSize.height))
    }
}
