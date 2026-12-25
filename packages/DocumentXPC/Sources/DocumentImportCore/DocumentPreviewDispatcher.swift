import DocumentMessages
import DocumentRecords
import Foundation

public enum DocumentPreviewReply<Surface> {
    case bytes(Data)
    case picture(Data, Surface)
    case empty
    case malformedInput
    case unavailable
    case internalError
    case cancelled
}

public struct DocumentPreviewDispatcher<Surface> {
    public typealias Register = ([() -> Void]) -> Void
    public typealias Reply = DocumentPreviewReply<Surface>

    private let layout: (Surface) -> DocumentSurfaceLayout
    public var receivedPDF: ((Data, () -> Void) -> (metadata: Data, surface: Surface, colorSpaces: Int)?)?
    public var naturalPDF: ((Data, Int, Bool) -> Data?)?
    public var favicon: ((DocumentFaviconInput, CGSize?) -> DocumentImagePreview?)?
    public var preparedSVG: (validate: (Data) -> Bool, render: (DocumentFaviconInput) -> DocumentImagePreview?)?
    public var wallpaper: ((DocumentWallpaperInput) -> DocumentWallpaperResult?)?
    public var boundedImage: ((DocumentFaviconInput) -> Data?)?
    public var recognize: ((Surface, DocumentRecognitionMode, ((Double) -> Void)?, @escaping Register) throws -> [DocumentRecognition]?)?
    public var liftSubject: ((Surface, Data, CGPoint?, @escaping Register) -> (metadata: Data, surface: Surface?)?)?

    public init(layout: @escaping (Surface) -> DocumentSurfaceLayout) {
        self.layout = layout
    }

    public func reply(to kind: DocumentRequestKind, data: Data = Data(), surface: Surface? = nil, progress: ((Double) -> Void)? = nil,
                      isCancelled: @escaping () -> Bool = { false }, whenCancelled: @escaping ((() -> Void)?) -> Void = { _ in }) -> Reply {
        guard !isCancelled() else { return .cancelled }
        let image = surface.map(layout)
        guard kind.accepts(bytes: data.count, image: image.map { ($0.width, $0.height) }), image?.isBitmap != false else { return .malformedInput }
        let register: Register = { actions in whenCancelled { actions.forEach { $0() } } }
        defer { whenCancelled(nil) }
        let result = dispatch(kind, data: data, surface: surface, progress: progress, isCancelled: isCancelled, register: register)
        return isCancelled() ? .cancelled : result
    }

    private func dispatch(_ kind: DocumentRequestKind, data: Data, surface: Surface?, progress: ((Double) -> Void)?,
                          isCancelled: @escaping () -> Bool, register: @escaping Register) -> Reply {
        switch kind {
        case .receivedPDF:
            guard DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { return .malformedInput }
            guard let receivedPDF else { return .unavailable }
            var rejected = false
            guard let page = receivedPDF(data, { rejected = true }) else { return rejected ? .malformedInput : .internalError }
            guard layout(page.surface).rasterFrame(page.metadata, colorSpaces: page.colorSpaces) != nil else { return .malformedInput }
            return .picture(page.metadata, page.surface)
        case let .naturalPDF(page, includeText):
            guard let naturalPDF else { return .unavailable }
            return raster(naturalPDF(data, page, includeText), page: page)
        case let .native(kind):
            return native(kind, data: data)
        case let .recognize(mode, reportsProgress):
            guard let surface, let recognize else { return .unavailable }
            let filter = reportsProgress ? progress.map { report in
                DocumentRecognitionProgress(deliver: { fraction in if !isCancelled() { report(fraction) } })
            } : nil
            do {
                guard let values = try recognize(surface, mode, filter?.update, register), !isCancelled(),
                      let bytes = DocumentRecordWire.encodeRecognitions(values) else { return .malformedInput }
                return .bytes(bytes)
            } catch { return .internalError }
        case let .liftSubject(point):
            guard let surface, let liftSubject else { return .unavailable }
            guard let result = liftSubject(surface, data, point, register) else { return .internalError }
            guard let output = result.surface else { return result.metadata.isEmpty ? .empty : .malformedInput }
            let pixels = layout(output)
            guard let subject = DocumentRecordWire.decode(DocumentSubject.self, data: result.metadata), subject.isValid,
                  pixels.isValid(width: subject.width, height: subject.height, pixelBytes: 4, format: 0x52474241) else { return .malformedInput }
            return .picture(result.metadata, output)
        case .warmUp, .text:
            return .unavailable
        }
    }

    private func raster(_ bytes: Data?, page: Int) -> Reply {
        guard let bytes, let frame = DocumentNaturalFrame.decode(bytes), page < frame.metadata.pageCount else { return .malformedInput }
        return .bytes(bytes)
    }

    private func native(_ kind: DocumentNativeKind, data: Data) -> Reply {
        switch kind {
        case .contact, .phone:
            return .unavailable
        case .wallpaper:
            guard let wallpaper else { return .unavailable }
            guard let input = DocumentWallpaperWire.decodeInput(data), let result = wallpaper(input),
                  let bytes = DocumentWallpaperWire.encode(result) else { return .malformedInput }
            return .bytes(bytes)
        case .favicon, .sizedImage:
            guard let favicon else { return .unavailable }
            guard let input = DocumentImageWire.decodeInput(data), kind != .sizedImage || (input.size.width >= 1 && input.size.height >= 1),
                  let image = favicon(input, kind == .sizedImage ? input.size : nil), let bytes = DocumentImageWire.encode(image) else { return .malformedInput }
            return .bytes(bytes)
        case .preparedSVG:
            guard let preparedSVG else { return .unavailable }
            guard let input = DocumentImageWire.decodeInput(data), input.data.count <= 8 * 1024 * 1024,
                  preparedSVG.validate(input.data), let image = preparedSVG.render(input),
                  let bytes = DocumentImageWire.encode(image) else { return .malformedInput }
            return .bytes(bytes)
        case .boundedImage:
            guard let boundedImage else { return .unavailable }
            guard let input = DocumentImageWire.decodeInput(data), (1 ... DocumentFilePreviewPolicy.maximumImageSide).contains(Double(input.size.width)),
                  (1 ... DocumentFilePreviewPolicy.maximumImageSide).contains(Double(input.size.height)) else { return .malformedInput }
            return raster(boundedImage(input), page: 0)
        }
    }
}
