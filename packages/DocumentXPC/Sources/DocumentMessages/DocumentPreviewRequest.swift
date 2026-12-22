import DocumentRecords
import Foundation

public struct DocumentPageRequest {
    public let data: Data
    public let page: Int
    public let includeText: Bool

    public init?(data: Data, page: Int, includeText: Bool) {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0, page <= Int(Int32.max) else { return nil }
        self.data = data
        self.page = page
        self.includeText = includeText
    }
}

public struct DocumentVectorRequest {
    public enum Kind: Int32 {
        case favicon = 4
        case sizedImage = 6
        case preparedSVG = 8
        case boundedImage = 9
    }

    public static let maximumBoundedSide: CGFloat = 2048
    public static let maximumPreparedBytes = 8 * 1024 * 1024
    public let kind: Kind
    public let input: DocumentFaviconInput

    public init?(kind: Kind, input: DocumentFaviconInput) {
        guard input.isValid else { return nil }
        let sized = input.size.width >= 1 && input.size.height >= 1
        switch kind {
        case .favicon: break
        case .sizedImage: guard sized else { return nil }
        case .preparedSVG: guard input.data.count <= Self.maximumPreparedBytes else { return nil }
        case .boundedImage: guard sized, input.size.width <= Self.maximumBoundedSide, input.size.height <= Self.maximumBoundedSide else { return nil }
        }
        self.kind = kind
        self.input = input
    }
}

public struct DocumentPixels {
    public static let maximumColorSpaceBytes = 1024 * 1024
    public let data: Data
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bgra: Bool
    public let colorSpace: Data

    public init?(data: Data, width: Int, height: Int, bytesPerRow: Int, bgra: Bool, colorSpace: Data = Data()) {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow), data.count == bytesPerRow * height,
              colorSpace.count <= Self.maximumColorSpaceBytes else { return nil }
        self.data = data
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.bgra = bgra
        self.colorSpace = colorSpace
    }
}

public enum DocumentPreviewRequest {
    case page(DocumentPageRequest)
    case vector(DocumentVectorRequest)
    case recognition(DocumentPixels, DocumentRecognitionMode, reportProgress: Bool)
    case subject(DocumentPixels, CGPoint?)

    public static let maximumBytes = DocumentLimits.maximumPixelBytes + DocumentPixels.maximumColorSpaceBytes + 1024
    private static let magic = Data([68, 79, 67, 82, 69, 81, 0, 1])

    public func encode() -> Data? {
        var writer = DocumentWireWriter(data: Self.magic)
        switch self {
        case let .page(request):
            writer.integer(1)
            writer.integer(request.page)
            writer.integer(request.includeText ? 1 : 0)
            writer.content(request.data)
        case let .vector(request):
            guard let input = DocumentImageWire.encode(request.input) else { return nil }
            writer.integer(2)
            writer.integer(Int(request.kind.rawValue))
            writer.content(input)
        case let .recognition(pixels, mode, reportProgress):
            writer.integer(3)
            writer.integer(Int(mode.rawValue))
            writer.integer(reportProgress ? 1 : 0)
            Self.write(pixels, to: &writer)
        case let .subject(pixels, point):
            guard Self.isValid(subject: pixels, point: point) else { return nil }
            writer.integer(4)
            writer.integer(point == nil ? 0 : 1)
            writer.number(Double(point?.x ?? 0))
            writer.number(Double(point?.y ?? 0))
            Self.write(pixels, to: &writer)
        }
        return writer.data
    }

    public static func decode(_ data: Data) -> DocumentPreviewRequest? {
        guard data.count <= maximumBytes, data.starts(with: magic) else { return nil }
        var reader = DocumentWireReader(data: data)
        guard let request = try? read(&reader), reader.offset == data.count else { return nil }
        return request
    }

    public func accepts(reply: Data) -> Bool {
        switch self {
        case let .page(request):
            return DocumentNaturalFrame.decode(reply, page: request.page) != nil || DocumentNaturalFrame.diagnostic(reply) != nil
        case let .vector(request) where request.kind == .boundedImage:
            guard let frame = DocumentNaturalFrame.decode(reply) else { return false }
            return CGFloat(frame.width) <= request.input.size.width && CGFloat(frame.height) <= request.input.size.height
        case .vector:
            return DocumentImageWire.decodePreview(reply) != nil
        case .recognition:
            return DocumentRecordWire.decodeRecognitions(reply) != nil
        case .subject:
            return DocumentSubjectFrame.decode(reply) != nil
        }
    }

    private static func read(_ reader: inout DocumentWireReader) throws -> DocumentPreviewRequest? {
        switch try reader.integer() {
        case 1:
            let page = try reader.integer(), includeText = try flag(&reader)
            return try DocumentPageRequest(data: reader.content(limit: DocumentLimits.maximumInputBytes), page: page, includeText: includeText).map { .page($0) }
        case 2:
            guard let kind = DocumentVectorRequest.Kind(rawValue: Int32(clamping: try reader.integer())),
                  let input = DocumentImageWire.decodeInput(try reader.content(limit: DocumentLimits.maximumInputBytes)) else { return nil }
            return DocumentVectorRequest(kind: kind, input: input).map { .vector($0) }
        case 3:
            guard let mode = DocumentRecognitionMode(rawValue: Int32(clamping: try reader.integer())) else { return nil }
            let reportProgress = try flag(&reader)
            return try pixels(&reader).map { .recognition($0, mode, reportProgress: reportProgress) }
        case 4:
            let selected = try flag(&reader), point = CGPoint(x: try reader.number(), y: try reader.number())
            guard let pixels = try pixels(&reader), isValid(subject: pixels, point: point), selected || point == .zero else { return nil }
            return .subject(pixels, selected ? point : nil)
        default:
            return nil
        }
    }

    private static func isValid(subject pixels: DocumentPixels, point: CGPoint?) -> Bool {
        pixels.width <= DocumentLimits.maximumSubjectSide && pixels.height <= DocumentLimits.maximumSubjectSide && !pixels.colorSpace.isEmpty && point.map { DocumentLimits.validPoint(x: Double($0.x), y: Double($0.y)) } != false
    }

    private static func flag(_ reader: inout DocumentWireReader) throws -> Bool {
        let value = try reader.integer()
        guard value <= 1 else { throw DocumentWireError.invalid }
        return value == 1
    }

    private static func write(_ pixels: DocumentPixels, to writer: inout DocumentWireWriter) {
        writer.integer(pixels.width)
        writer.integer(pixels.height)
        writer.integer(pixels.bytesPerRow)
        writer.integer(pixels.bgra ? 1 : 0)
        writer.content(pixels.colorSpace)
        writer.content(pixels.data)
    }

    private static func pixels(_ reader: inout DocumentWireReader) throws -> DocumentPixels? {
        let width = try reader.integer(), height = try reader.integer(), bytesPerRow = try reader.integer(), bgra = try flag(&reader)
        let colorSpace = try reader.content(limit: DocumentPixels.maximumColorSpaceBytes)
        return DocumentPixels(data: try reader.content(limit: DocumentLimits.maximumPixelBytes), width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, colorSpace: colorSpace)
    }
}
