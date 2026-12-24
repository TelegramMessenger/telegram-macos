import DocumentImportCore
import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices
import Svg

struct PortableDocumentPicture: DocumentPicture {
    private static let mostPixels = CGFloat(IsolatedMessage.maximumInlineBytes / 4 - 1 << 15)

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

    private static func isMarkup(_ data: Data) -> Bool {
        let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return start.first { !($0 == 32 || (9 ... 13).contains($0)) } == UInt8(ascii: "<")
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
