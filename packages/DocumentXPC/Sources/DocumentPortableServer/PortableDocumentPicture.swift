import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices
import Svg

struct PortableDocumentPicture: DocumentPicture {
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)
    private static let maximumPreparedBytes = 8 * 1024 * 1024
    static let maximumPreviewPixels = min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - DocumentImageWire.previewHeaderBytes) / 4

    private let picture: SvgColorPicture
    var size: CGSize { picture.size }
    var isBitmap: Bool { false }
    var pageCount: Int? { nil }

    private init?(_ data: Data) {
        guard DocumentSVGPreflight.isAcceptable(data, allowsDoctype: true), let picture = SvgColorPicture(data) else { return nil }
        self.picture = picture
    }

    static func answer(_ kind: DocumentRequestKind, data: Data) -> Result<Data, IsolatedFailureCode> {
        var failure = IsolatedFailureCode.malformedInput
        let renderer = DocumentPictureRenderer { data -> PortableDocumentPicture? in
            if Self.isMarkup(data) { return Self(data) }
            failure = .unsupportedInput
            return nil
        }
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.boundedImage = { renderer.bounded($0).flatMap(encoded) }
        previews.naturalPDF = { renderer.page($1, of: $0, includeText: $2).flatMap(encoded) }
        guard case let .bytes(reply) = previews.reply(to: kind, data: data) else { return .failure(failure) }
        return .success(reply)
    }

    static func preparedSVG(_ data: Data) -> Result<Data, IsolatedFailureCode> {
        var failure = IsolatedFailureCode.malformedInput
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.preparedSVG = (validate: { bytes in
            validatePreparedSvg(bytes) { $0 <= 4096 && $1 <= 4096 }
        }, render: { input in
            guard input.data.count >= 8, input.data.count <= Self.maximumPreparedBytes else { return nil }
            let rawWidth = Self.littleEndian32(input.data, at: 0), rawHeight = Self.littleEndian32(input.data, at: 4)
            let target = input.size == .zero ? CGSize(width: CGFloat(rawWidth), height: CGFloat(rawHeight)) : input.size
            let width = Int((target.width * input.scale).rounded(.up)), height = Int((target.height * input.scale).rounded(.up))
            guard width >= 1, height >= 1, width <= 8192, height <= 8192 else { return nil }
            guard width <= Self.maximumPreviewPixels / height else {
                failure = .resourceLimit
                return nil
            }
            let parserBytes = max(1 << 20, min(128 << 20, input.data.count * 64))
            SvgSetWorkingMemoryLimit(UInt(parserBytes))
            defer { SvgSetWorkingMemoryLimit(0) }
            let raster = createPreparedSvgImage(input.data, input.size, SvgColor(red: 0, green: 0, blue: 0, alpha: 0), input.scale)
            guard !SvgWorkingMemoryLimitExceeded() else {
                failure = .resourceLimit
                return nil
            }
            guard let raster, raster.width == width, raster.height == height, raster.bytesPerRow == width * 4, raster.pixels.count == width * height * 4 else { return nil }
            return DocumentImagePreview(data: Data(Self.swapRedBlue(raster.pixels)), width: width, height: height, size: CGSize(width: width, height: height))
        })
        guard case let .bytes(reply) = previews.reply(to: .native(.preparedSVG), data: data) else { return .failure(failure) }
        guard reply.count <= IsolatedMessage.maximumInlineBytes else { return .failure(.resourceLimit) }
        return .success(reply)
    }

    static func iconSVG(_ input: DocumentFaviconInput, fitting target: CGSize?, pixelLimit: Int) -> Result<DocumentImagePreview, IsolatedFailureCode> {
        guard input.isValid, pixelLimit >= 1 else { return .failure(.malformedInput) }
        let parserBytes = max(1 << 20, min(128 << 20, input.data.count * 64))
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        if DocumentSVGPreflight.isAcceptable(input.data, allowsDoctype: true), let picture = SvgColorPicture(input.data) {
            guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
            let natural = picture.size
            guard natural.width.isFinite, natural.height.isFinite, natural.width >= 1, natural.height >= 1, natural.width <= 8192, natural.height <= 8192 else { return .failure(.malformedInput) }
            let logical: CGSize
            var scale: CGFloat
            let cap = (CGFloat(pixelLimit) / (natural.width * natural.height)).squareRoot()
            if let target {
                guard target.width.isFinite, target.height.isFinite, target.width >= 1, target.height >= 1, target.width <= 8192, target.height <= 8192 else { return .failure(.malformedInput) }
                logical = target
                scale = min(min(target.width / natural.width, target.height / natural.height) * input.scale, cap)
            } else {
                logical = natural
                scale = min(1, cap)
            }
            for _ in 0 ..< 16 {
                let w = Int((natural.width * scale).rounded(.up)), h = Int((natural.height * scale).rounded(.up))
                if w >= 1, h >= 1, w <= 8192, h <= 8192, w <= pixelLimit / h { break }
                scale *= 0.99
            }
            guard scale.isFinite, scale > 0, let raster = picture.image(scale: scale) else { return .failure(SvgWorkingMemoryLimitExceeded() ? .resourceLimit : .malformedInput) }
            guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
            guard raster.width >= 1, raster.height >= 1, raster.width <= pixelLimit / raster.height, raster.bytesPerRow == raster.width * 4, raster.pixels.count == raster.width * raster.height * 4 else { return .failure(.malformedInput) }
            return .success(DocumentImagePreview(data: Data(Self.swapRedBlue(raster.pixels)), width: raster.width, height: raster.height, size: logical))
        }
        guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
        guard input.allowSVG, DocumentSVGPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data), prepared.count >= 8 else {
            return .failure(SvgWorkingMemoryLimitExceeded() ? .resourceLimit : .malformedInput)
        }
        guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
        let preparedWidth = Self.littleEndian32(prepared, at: 0), preparedHeight = Self.littleEndian32(prepared, at: 4)
        guard preparedWidth >= 1, preparedWidth <= 8192, preparedHeight >= 1, preparedHeight <= 8192 else { return .failure(.malformedInput) }
        let renderSize = target ?? (input.size == .zero ? CGSize(width: preparedWidth, height: preparedHeight) : input.size)
        guard renderSize.width >= 1, renderSize.height >= 1, renderSize.width <= 8192, renderSize.height <= 8192 else { return .failure(.malformedInput) }
        let width = Int((renderSize.width * input.scale).rounded(.up)), height = Int((renderSize.height * input.scale).rounded(.up))
        guard width >= 1, height >= 1, width <= 8192, height <= 8192 else { return .failure(.malformedInput) }
        guard width <= pixelLimit / height else { return .failure(.resourceLimit) }
        guard let raster = createPreparedSvgImage(prepared, renderSize, SvgColor(red: 0, green: 0, blue: 0, alpha: 0), input.scale) else {
            return .failure(SvgWorkingMemoryLimitExceeded() ? .resourceLimit : .malformedInput)
        }
        guard !SvgWorkingMemoryLimitExceeded() else { return .failure(.resourceLimit) }
        guard raster.width == width, raster.height == height, raster.bytesPerRow == width * 4, raster.pixels.count == width * height * 4 else { return .failure(.malformedInput) }
        return .success(DocumentImagePreview(data: Data(Self.swapRedBlue(raster.pixels)), width: width, height: height, size: renderSize))
    }

    static func isMarkup(_ data: Data) -> Bool {
        let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return start.first { !($0 == 32 || (9 ... 13).contains($0)) } == UInt8(ascii: "<")
    }

    private static func littleEndian32(_ data: Data, at offset: Int) -> Int {
        let base = data.startIndex + offset
        return Int(data[base]) | (Int(data[base + 1]) << 8) | (Int(data[base + 2]) << 16) | (Int(data[base + 3]) << 24)
    }

    private static func swapRedBlue(_ pixels: [UInt8]) -> [UInt8] {
        var pixels = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        return pixels
    }

    private static func encoded(_ page: DocumentPictureRenderer<Self>.Page) -> Data? { DocumentNaturalFrame.encode(page.metadata).map { $0 + page.image } }

    func select(page _: Int) {}
    func fitted(to _: CGSize) -> Self? { nil }
    func contents(ofPage _: Int, includeText _: Bool) -> (text: String, pageCount: Int, size: CGSize)? { nil }

    func raster(scale: CGFloat?) -> (image: Data, width: Int, height: Int)? {
        let scale = scale ?? 2, pixels = size.width * size.height * scale * scale
        return picture.image(scale: scale * min(1, (Self.mostPixels / pixels).squareRoot())).map { (Data($0.pixels), $0.width, $0.height) }
    }
}
