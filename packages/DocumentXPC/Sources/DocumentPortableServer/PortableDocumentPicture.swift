import DocumentIcons
import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import LoomWireBytes
import PlatformServices
import Svg

struct PortableDocumentPicture: DocumentPicture {
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)

    private enum Content { case drawing(SvgColorPicture), image(SvgImage) }

    private let content: Content
    private(set) var size: CGSize
    private let density: CGFloat
    private var usualScale: CGFloat
    var isBitmap: Bool { false }
    var pageCount: Int? { nil }

    private init(content: Content, size: CGSize, density: CGFloat, usualScale: CGFloat) {
        (self.content, self.size, self.density, self.usualScale) = (content, size, density, usualScale)
    }

    private init?(_ data: Data, density: CGFloat? = nil) {
        guard DocumentSVGPreflight.isAcceptable(data, allowsDoctype: true), let picture = SvgColorPicture(data, fonts: PortableFonts.fonts, reader: Self.embedded) else { return nil }
        self.init(content: .drawing(picture), size: picture.size, density: density ?? 1, usualScale: density == nil ? 2 : 1)
    }

    private static func embedded(_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgImage? {
        guard file.starts(with: PortableIcon.png), let picture = IconPNG([UInt8](file), pixelLimit: 1 << 24), allows(picture.width * picture.height), let image = picture.preview(nil) else { return nil }
        return SvgImage(width: image.width, height: image.height, bytesPerRow: image.width * 4, pixels: swapRedBlue([UInt8](image.data)))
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
        previews.preparedSVG = (validate: { validatePreparedSvg($0) { $0 <= 4096 && $1 <= 4096 } }, render: { input in
            func side(_ offset: Int) -> CGFloat { CGFloat(LoomWireBytes.word(input.data, at: input.data.startIndex + offset, as: UInt32.self)) }
            let size = input.size == .zero ? CGSize(width: side(0), height: side(4)) : input.size
            let isTooLarge = (size.width * input.scale).rounded(.up) * (size.height * input.scale).rounded(.up) > mostPixels
            switch limited(input.data, { isTooLarge ? nil : createPreparedSvgImage(input.data, input.size, nil, input.scale) }) {
            case let .success(image): return preview(image, size: CGSize(width: image.width, height: image.height))
            case let .failure(code): failure = isTooLarge ? .resourceLimit : code
            }
            return nil
        })
        guard case let .bytes(reply) = previews.reply(to: .native(.preparedSVG), data: data) else { return .failure(failure) }
        return .success(reply)
    }

    static func icon(_ input: DocumentFaviconInput, fitting target: CGSize?) -> Result<DocumentImagePreview, IsolatedFailureCode> {
        let renderer = DocumentPictureRenderer { Self($0, density: input.scale) }
        return limited(input.data) { renderer.icon(input, fitting: target, vector: prepared) }.map { preview($0.image, size: $0.size) }
    }

    private static func prepared(_ input: DocumentFaviconInput) -> Self? {
        guard DocumentSVGPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data) else { return nil }
        return createPreparedSvgImage(prepared, input.size, nil, input.scale).map { Self(content: .image($0), size: input.size, density: input.scale, usualScale: 1) }
    }

    private static func limited<Value>(_ data: Data, _ draw: () -> Value?) -> Result<Value, IsolatedFailureCode> {
        SvgSetWorkingMemoryLimit(UInt(max(1 << 20, min(128 << 20, data.count * 64))))
        defer { SvgSetWorkingMemoryLimit(0) }
        let value = draw()
        if SvgWorkingMemoryLimitExceeded() { return .failure(.resourceLimit) }
        return value.map(Result.success) ?? .failure(.malformedInput)
    }

    private static func preview(_ image: SvgImage, size: CGSize) -> DocumentImagePreview {
        DocumentImagePreview(data: Data(swapRedBlue(image.pixels)), width: image.width, height: image.height, size: size)
    }

    static func swapRedBlue(_ pixels: [UInt8]) -> [UInt8] {
        var pixels = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        return pixels
    }

    static func isMarkup(_ data: Data) -> Bool {
        let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return start.first { !($0 == 32 || (9 ... 13).contains($0)) } == UInt8(ascii: "<")
    }

    private static func encoded(_ page: DocumentPictureRenderer<Self>.Page) -> Data? { DocumentNaturalFrame.encode(page.metadata).map { $0 + Data(page.image.pixels) } }

    func select(page _: Int) {}

    func fitted(to target: CGSize) -> Self? {
        var fitted = self
        fitted.size = target
        guard case let .drawing(drawing) = content else { return fitted }
        let bounds = CGSize(width: target.width * density, height: target.height * density)
        guard let scale = DocumentPictureRenderer<Self>.scale(of: drawing.size, bounds: bounds, scale: .greatestFiniteMagnitude, isVector: true) else { return nil }
        fitted.usualScale = scale
        return fitted
    }

    func contents(ofPage _: Int, includeText _: Bool) -> (text: String, pageCount: Int, size: CGSize)? { nil }

    func raster(scale: CGFloat?) -> (image: SvgImage, width: Int, height: Int)? {
        let picture: SvgImage?
        switch content {
        case let .image(image): picture = image
        case let .drawing(drawing):
            let scale = scale ?? usualScale, pixels = drawing.size.width * drawing.size.height * scale * scale
            picture = drawing.image(scale: scale * min(1, (Self.mostPixels / pixels).squareRoot()))
        }
        return picture.map { ($0, $0.width, $0.height) }
    }
}
