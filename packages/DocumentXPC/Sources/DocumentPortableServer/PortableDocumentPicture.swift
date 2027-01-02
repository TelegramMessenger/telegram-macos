import DocumentIcons
import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices
import Svg
import TelegramRust

struct PortableDocumentPicture: DocumentPicture {
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)

    private enum Content { case drawing(SvgColorPicture), image(SvgImage) }

    private let content: Content
    let size: CGSize
    private let usualScale: CGFloat
    var isBitmap: Bool { false }
    var pageCount: Int? { nil }

    private init(content: Content, size: CGSize, usualScale: CGFloat) {
        (self.content, self.size, self.usualScale) = (content, size, usualScale)
    }

    private init?(_ data: Data, usualScale: CGFloat = 2) {
        guard SvgPreflight.isAcceptable(data, allowsDoctype: true), let picture = SvgColorPicture(data, fonts: PortableFonts.fonts, reader: Self.embedded) else { return nil }
        self.init(content: .drawing(picture), size: picture.size, usualScale: usualScale)
    }

    private static func embedded(_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgImage? {
        guard file.starts(with: PortableIcon.png) else { return nil }
        let bytes = [UInt8](file)
        var size = [UInt8](repeating: 0, count: 4)
        guard telegram_png_dimensions(1 << 24, bytes, bytes.count, &size, 4) == TELEGRAM_RUST_DONE else { return nil }
        var reader = TelegramRustReader(size)
        guard let frame = reader.word(UInt32.self) else { return nil }
        let width = Int(frame & 0xffff)
        let height = Int(frame >> 16)
        guard allows(width * height), let pixels = telegram_png_pixels(UInt64(frame), bytes, bytes.count).bytes,
              pixels.count == width * height * 4 else { return nil }
        return SvgImage(width: width, height: height, bytesPerRow: width * 4, pixels: swapRedBlue(pixels))
    }

    static func renderer(failure: @escaping (IsolatedFailureCode) -> Void) -> DocumentPictureRenderer<Self> {
        DocumentPictureRenderer { data in
            if isSVGMarkup(data) { return Self(data) }
            failure(.unsupportedInput)
            return nil
        }
    }

    static func icon(_ input: DocumentFaviconInput, failure: (IsolatedFailureCode) -> Void) -> DocumentImagePreview? {
        if let icon = PortableIcon(input.data) {
            let limit = min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - DocumentImageWire.previewHeaderBytes)
            return icon.preview(pixelLimit: limit / 4)?.image
        }
        guard isSVGMarkup(input.data) else {
            failure(.unsupportedInput)
            return nil
        }
        let renderer = DocumentPictureRenderer { Self($0, usualScale: 1) }
        switch limited(input.data, { renderer.icon(input, vector: prepared) }) {
        case let .success(rendered): return preview(rendered.image, size: rendered.size)
        case let .failure(code): failure(code); return nil
        }
    }

    private static func prepared(_ input: DocumentFaviconInput) -> Self? {
        guard SvgPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data) else { return nil }
        return createPreparedSvgImage(prepared, input.size, nil, input.scale).map { Self(content: .image($0), size: input.size, usualScale: 1) }
    }

    static func limited<Value>(_ data: Data, _ draw: () -> Value?) -> Result<Value, IsolatedFailureCode> {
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

    static func encoded(_ page: DocumentPictureRenderer<Self>.Page) -> Data? { DocumentNaturalFrame.encode(page.metadata).map { $0 + Data(page.image.pixels) } }

    func select(page _: Int) {}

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
