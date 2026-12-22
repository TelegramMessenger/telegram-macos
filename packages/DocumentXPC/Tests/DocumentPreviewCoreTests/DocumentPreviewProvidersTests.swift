import DocumentMessages
import DocumentPreviewCore
import DocumentRecords
import PlatformServices
import XCTest

private struct Raster: DocumentRaster {
    let width: Int
    let height: Int
    var missing = 0

    var pixels: Data { Data(repeating: 7, count: width * height * 4 - missing) }
}

private struct FixtureDocument: DocumentPageSource {
    static let valid = Data("%PDF-1.7 two pages %%EOF".utf8)
    static let picture = Data("picture".utf8)
    static var logicalSize = CGSize(width: 6, height: 4)
    static var raster: Raster?
    static var pages = 2
    static var pageSize: CGSize? = CGSize(width: 12, height: 8)
    let pageCount: Int?
    let isBitmap = false

    init?(data: Data) {
        let paged = data.starts(with: Data("%PDF-".utf8)) && data.suffix(5) == Data("%%EOF".utf8)
        guard paged || data == Self.picture else { return nil }
        pageCount = paged ? Self.pages : nil
    }

    var size: CGSize { Self.logicalSize }
    func select(_ page: Int) {}
    func image(scale: CGFloat?) -> Raster? {
        Self.raster ?? Raster(width: Int((size.width * (scale ?? 1)).rounded(.up)), height: Int((size.height * (scale ?? 1)).rounded(.up)))
    }
    func content(page: Int, includeText: Bool) -> (text: String, size: CGSize)? {
        Self.pageSize.map { (includeText ? "page \(page)" : "", $0) }
    }

    static func reset() {
        logicalSize = CGSize(width: 6, height: 4)
        raster = nil
        pages = 2
        pageSize = CGSize(width: 12, height: 8)
    }
}

private final class FixtureRenderer: DocumentVectorRenderer {
    var prepared = Data([12, 0, 0, 0, 8, 0, 0, 0])
    var missing = 0
    var parsed = 0

    func decode(_ data: Data) -> Raster? { data == FixtureDocument.picture ? Raster(width: 3, height: 2) : nil }
    func prepare(_ svg: Data) -> Data? {
        parsed += 1
        return prepared
    }
    func render(prepared: Data, size: CGSize, scale: CGFloat) -> Raster? {
        Raster(width: Int(size.width * scale), height: Int(size.height * scale), missing: missing)
    }
    func image(_ bitmap: Raster, size: CGSize) -> Raster { bitmap }
    func bitmap(of image: Raster) -> Raster? { image }
    func resize(_ image: Raster, to size: CGSize) -> Raster? { Raster(width: Int(size.width), height: Int(size.height)) }
    func size(of image: Raster) -> CGSize { CGSize(width: image.width, height: image.height) }
    func preview(_ bitmap: Raster, size: CGSize) -> DocumentImagePreview? {
        DocumentImagePreview(data: bitmap.pixels, width: bitmap.width, height: bitmap.height, size: size)
    }
}

final class DocumentPreviewProvidersTests: XCTestCase {
    private typealias Providers = DocumentPreviewProviders<DocumentPixels, Data>
    private let svg = Data("<?xml version='1.0' encoding='UTF-8'?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"8\"><rect width=\"12\" height=\"8\"/></svg>".utf8)
    private let pages = Providers(page: Providers.pages(FixtureDocument.self) { DocumentNaturalFrame.encode($0, pixels: $1.pixels) })

    override func tearDown() {
        FixtureDocument.reset()
    }

    private func pageRequest(_ data: Data = FixtureDocument.valid, page: Int = 0, includeText: Bool = false) throws -> Data {
        try XCTUnwrap(DocumentPreviewRequest.page(XCTUnwrap(DocumentPageRequest(data: data, page: page, includeText: includeText))).encode())
    }

    private func vectorRequest(_ data: Data, kind: DocumentVectorRequest.Kind = .favicon, size: CGSize = CGSize(width: 6, height: 4), allowSVG: Bool = true) throws -> Data {
        try XCTUnwrap(DocumentPreviewRequest.vector(XCTUnwrap(DocumentVectorRequest(kind: kind, input: DocumentFaviconInput(data: data, size: size, scale: 2, allowSVG: allowSVG)))).encode())
    }

    private func pixels(side: Int = 4, missing: Int = 0, colorSpace: Data = Data()) -> DocumentPixels? {
        DocumentPixels(data: Data(repeating: 3, count: side * side * 4 - missing), width: side, height: side, bytesPerRow: side * 4, bgra: true, colorSpace: colorSpace)
    }

    private func observation(_ text: String, x: CGFloat = 0.25) -> DocumentRecognition {
        DocumentRecognition(kind: .text, text: text, topLeft: CGPoint(x: x, y: 0.75), topRight: CGPoint(x: 0.5, y: 0.75), bottomLeft: CGPoint(x: x, y: 0.5), bottomRight: CGPoint(x: 0.5, y: 0.5), boundingBox: CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.25))
    }

    func testPagePreviewThroughTheCodec() throws {
        let reply = try XCTUnwrap(pages.reply(to: pageRequest(page: 1, includeText: true)))
        let page = try XCTUnwrap(DocumentNaturalFrame.decode(reply, page: 1))
        XCTAssertEqual([page.width, page.height, page.metadata.pageCount], [6, 4, 2])
        XCTAssertEqual(page.metadata.text, "page 1")
        XCTAssertEqual(page.metadata.pageSize, CGSize(width: 12, height: 8))
        XCTAssertEqual(reply.dropFirst(page.pixelOffset), Raster(width: 6, height: 4).pixels)
        XCTAssertNil(DocumentNaturalFrame.decode(reply, page: 2))
    }

    func testPageFailuresNameTheirStageAndCarryNoPixels() throws {
        func stage(_ data: Data = FixtureDocument.valid, page: Int = 0, includeText: Bool = false) throws -> String? {
            let reply = try XCTUnwrap(pages.reply(to: pageRequest(data, page: page, includeText: includeText)))
            XCTAssertNil(DocumentNaturalFrame.decode(reply))
            return DocumentNaturalFrame.diagnostic(reply)
        }
        for count in 1 ..< FixtureDocument.valid.count {
            XCTAssertEqual(try stage(FixtureDocument.valid.prefix(count)), "image import")
        }
        XCTAssertEqual(try stage(page: 2), "page selection")
        XCTAssertEqual(try stage(FixtureDocument.picture, includeText: true), "page selection")
        FixtureDocument.pageSize = nil
        XCTAssertEqual(try stage(), "PDF geometry")
        XCTAssertEqual(try stage(includeText: true), "PDF text")
        for size in [CGSize(width: CGFloat.infinity, height: 1), CGSize(width: 1, height: -1)] {
            FixtureDocument.pageSize = size
            XCTAssertEqual(try stage(), "metadata")
        }
        for count in [0, 100001] {
            FixtureDocument.pages = count
            XCTAssertEqual(try stage(), "page selection")
        }
        FixtureDocument.reset()
        for size in [CGSize(width: CGFloat.nan, height: 4), CGSize(width: 0.5, height: 4), CGSize(width: 6, height: 8193)] {
            FixtureDocument.logicalSize = size
            XCTAssertEqual(try stage(), "logical dimensions")
        }
        FixtureDocument.reset()
        for raster in [Raster(width: 0, height: 4), Raster(width: 8193, height: 1), Raster(width: .max, height: 1), Raster(width: 1, height: -1)] {
            FixtureDocument.raster = raster
            XCTAssertEqual(try stage(), "raster creation")
        }
        FixtureDocument.raster = Raster(width: 8192, height: 4096)
        XCTAssertEqual(try stage(FixtureDocument.picture), "raster bounds")
        FixtureDocument.raster = Raster(width: 6, height: 4, missing: 1)
        XCTAssertEqual(try stage(), "pixel context")
    }

    func testVectorScaleStaysWithinItsLimits() throws {
        func scale(_ width: CGFloat, _ height: CGFloat, bounds: CGSize? = nil, vector: Bool = true) -> CGFloat? {
            DocumentPagePreview.naturalScale(imageSize: CGSize(width: width, height: height), bounds: bounds, scale: 2, vector: vector)
        }
        XCTAssertNil(scale(800, 100))
        XCTAssertNil(scale(8192, 8192, vector: false))
        for (width, height) in [(8192, 8192), (8192, 4096), (4097, 1025), (8191, 3001)] as [(CGFloat, CGFloat)] {
            let result = try XCTUnwrap(scale(width, height))
            XCTAssertLessThanOrEqual((width * result).rounded(.up) * (height * result).rounded(.up), CGFloat(DocumentLimits.maximumVectorPixels))
        }
        XCTAssertEqual(scale(100, 50, bounds: CGSize(width: 2048, height: 2048)), 2)
        XCTAssertEqual(scale(400, 200, bounds: CGSize(width: 100, height: 100)), 0.25)

        FixtureDocument.logicalSize = CGSize(width: 24, height: 12)
        let reply = try XCTUnwrap(pages.reply(to: vectorRequest(FixtureDocument.picture, kind: .boundedImage)))
        let page = try XCTUnwrap(DocumentNaturalFrame.decode(reply))
        XCTAssertEqual([page.width, page.height], [6, 3])
        FixtureDocument.raster = Raster(width: 7, height: 3)
        XCTAssertEqual(pages.reply(to: try vectorRequest(FixtureDocument.picture, kind: .boundedImage)), Data())
    }

    func testSVGPreviewThroughTheCodec() throws {
        let renderer = FixtureRenderer(), providers = Providers(vector: Providers.vectors(renderer))
        for (kind, data, size) in [(.favicon, svg, [12, 8]), (.sizedImage, svg, [6, 4]), (.preparedSVG, renderer.prepared, [12, 8]), (.favicon, FixtureDocument.picture, [3, 2])] as [(DocumentVectorRequest.Kind, Data, [Int])] {
            let preview = try XCTUnwrap(DocumentImageWire.decodePreview(XCTUnwrap(providers.reply(to: vectorRequest(data, kind: kind)))))
            XCTAssertEqual([preview.width, preview.height], size)
            XCTAssertEqual(preview.data, Raster(width: size[0], height: size[1]).pixels)
        }
        XCTAssertEqual(renderer.parsed, 2)
        renderer.missing = 1
        XCTAssertEqual(providers.reply(to: try vectorRequest(svg)), Data())
        renderer.missing = 0
        for prepared in [Data(), Data([12, 0, 0, 0, 8, 0, 0]), Data([0, 0, 0, 0, 8, 0, 0, 0]), Data([1, 32, 0, 0, 8, 0, 0, 0]), Data(repeating: 255, count: 8)] {
            renderer.prepared = prepared
            XCTAssertEqual(providers.reply(to: try vectorRequest(svg)), Data())
        }
    }

    func testMalformedSVGNeverReachesTheRenderer() throws {
        let renderer = FixtureRenderer(), providers = Providers(vector: Providers.vectors(renderer))
        let malformed = ["<!DOCTYPE svg><svg/>", "<!DOCTYPE svg [<!ENTITY a \"b\">]><svg/>", "<svg><!ENTITY a \"b\"></svg>", "<svg>\0</svg>", "<?xml version=\"1.0\"", "<?xml encoding?><svg/>", "<?xml encoding=utf-8?><svg/>", "<?xml encoding=\"utf-8?><svg/>", " \n<?xml encoding=\"utf-16\"?><svg/>", "\u{feff}<?xml encoding='ISO-8859-1'?><svg/>"].map { Data($0.utf8) } + [Data([0x3c, 0xff, 0x3e]), try XCTUnwrap("<svg/>".data(using: .utf16))]
        for data in malformed {
            XCTAssertFalse(DocumentSVGPreflight.isAcceptable(data), String(decoding: data, as: UTF8.self))
            XCTAssertEqual(providers.reply(to: try vectorRequest(data)), Data())
        }
        XCTAssertEqual(providers.reply(to: try vectorRequest(svg, allowSVG: false)), Data())
        for prepared in [Data(repeating: 255, count: 8), Data([1, 0, 0, 0, 1, 0, 0, 0, 255]), Data([1, 0, 0, 0, 1, 0, 0, 0, 1]), Data([1, 0, 0, 0, 1, 0, 0, 0, 4, 0, 0, 128, 127, 0, 0, 0, 0])] {
            XCTAssertEqual(providers.reply(to: try vectorRequest(prepared, kind: .preparedSVG)), Data())
        }
        XCTAssertEqual(renderer.parsed, 0)
    }

    func testRecognitionThroughTheCodec() throws {
        var values = [observation("Telegram"), observation("Привет")], fractions: [Double] = [], registered = 0
        let providers = Providers(recognition: { pixels, mode, context in
            XCTAssertEqual([pixels.width, pixels.height, pixels.bytesPerRow, pixels.data.count], [4, 4, 16, 64])
            XCTAssertEqual(mode, .textAndQR)
            context.register {}
            context.progress?(0.5)
            return .value(values)
        })
        let context = DocumentPreviewContext(progress: { fractions.append($0) }, register: { _ in registered += 1 })
        func reply(reportProgress: Bool = false) throws -> Data? {
            providers.reply(to: try XCTUnwrap(DocumentPreviewRequest.recognition(XCTUnwrap(pixels()), .textAndQR, reportProgress: reportProgress).encode()), context: context)
        }
        XCTAssertEqual(DocumentRecordWire.decodeRecognitions(try XCTUnwrap(reply()))?.map(\.text), ["Telegram", "Привет"])
        XCTAssertEqual(fractions, [])
        XCTAssertNotNil(try reply(reportProgress: true))
        XCTAssertEqual(fractions, [0.5])
        XCTAssertEqual(registered, 2)
        for invalid in [Array(repeating: observation("a"), count: DocumentLimits.maximumObservations + 1), [observation("a", x: .nan)], [observation("a", x: 1.02)], [observation(String(repeating: "a", count: DocumentLimits.maximumTextUnits + 1))]] {
            values = invalid
            XCTAssertEqual(try reply(), Data())
        }
    }

    func testObservationsStopAtTheLimit() {
        let limit = DocumentLimits.maximumObservations
        func collect(_ text: Int?, _ codes: Int, valid: Bool = true) -> Int? {
            DocumentRecognitionPreview.collect(text: text.map { Array(0 ..< $0) }, codes: Array(0 ..< codes), textRecord: { $0 == 0 ? nil : self.observation("a") }, codeRecord: { _ in self.observation("b", x: valid ? 0 : .infinity) })?.count
        }
        XCTAssertEqual(collect(3, 2), 4)
        XCTAssertEqual(collect(limit, 1), limit)
        for rejected in [collect(nil, 0), collect(limit + 1, 0), collect(limit, 2), collect(0, limit + 1), collect(1, 1, valid: false)] {
            XCTAssertNil(rejected)
        }
    }

    func testTransientFailuresStayApartFromRejections() {
        struct Failure: Error {}
        func reply(_ preferred: () throws -> [DocumentRecognition]?, _ fallback: () throws -> [DocumentRecognition]?) -> Int? {
            DocumentRecognitionPreview.recognize(preferred: preferred, fallback: fallback).map { DocumentRecordWire.encode($0) }.data.map { DocumentRecordWire.decodeRecognitions($0)?.count ?? -1 }
        }
        XCTAssertNil(reply({ throw Failure() }, { throw Failure() }))
        XCTAssertEqual(reply({ nil }, { nil }), -1)
        XCTAssertEqual(reply({ nil }, { throw Failure() }), -1)
        XCTAssertEqual(reply({ throw Failure() }, { nil }), -1)
        XCTAssertEqual(reply({ throw Failure() }, { [] }), 0)
        XCTAssertEqual(reply({ [] }, { XCTFail("The first result is final"); return nil }), 0)
    }

    func testSubjectThroughTheCodec() throws {
        let rect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        var lifted = (subject: DocumentSubject(width: 2, height: 2, rect: rect), pixels: Data(repeating: 9, count: 16))
        let providers = Providers(subject: { _, point, _ in point == CGPoint(x: 0, y: 1) ? .value(lifted) : .rejected })
        func reply(_ point: CGPoint?) throws -> Data? {
            providers.reply(to: try XCTUnwrap(DocumentPreviewRequest.subject(XCTUnwrap(pixels(colorSpace: Data([0]))), point).encode()))
        }
        let data = try XCTUnwrap(reply(CGPoint(x: 0, y: 1)))
        let result = try XCTUnwrap(DocumentSubjectFrame.decode(data))
        XCTAssertEqual(result.subject.rect, rect)
        XCTAssertEqual(result.pixels, lifted.pixels)
        for count in 0 ..< data.count {
            XCTAssertNil(DocumentSubjectFrame.decode(data.prefix(count)))
        }
        XCTAssertNil(DocumentSubjectFrame.decode(data + Data([0])))
        XCTAssertEqual(try reply(nil), Data())
        lifted.pixels = Data(count: 15)
        XCTAssertEqual(try reply(CGPoint(x: 0, y: 1)), Data())
        lifted = (DocumentSubject(width: 2, height: 2, rect: CGRect(x: 0.9, y: 0, width: 0.5, height: 0.5)), Data(count: 16))
        XCTAssertEqual(try reply(CGPoint(x: 0, y: 1)), Data())
    }

    func testRequestsAndRepliesTravelInTheSharedEnvelope() throws {
        let operation = IsolatedOperation(id: IsolatedOperationID(rawValue: 1), maximumRequestBytes: DocumentPreviewRequest.maximumBytes, maximumReplyBytes: DocumentLimits.maximumReplyBytes, timeLimit: 5,
                                          validateRequest: { DocumentPreviewRequest.decode($0) != nil },
                                          validateReply: { reply, request in DocumentPreviewRequest.decode(request)?.accepts(reply: reply) == true })
        let helper = IsolatedHelper(name: "DocumentPreviewHelper", operations: [operation]), helpers = HeadlessIsolatedHelpers()
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(helper)
        let page = Providers.pages(FixtureDocument.self) { DocumentNaturalFrame.encode($0, pixels: $1.pixels) }
        let providers = Providers(page: page, vector: Providers.vectors(FixtureRenderer()), recognition: { _, _, _ in .value([self.observation("Telegram")]) })
        var forged: Data?
        helpers.handle(helper.name) { request, answer in
            switch forged ?? providers.reply(to: request.payload) {
            case nil: answer(.failure(.unsupportedInput))
            case let reply? where reply.isEmpty: answer(.failure(.malformedInput))
            case let reply?: answer(.reply(reply))
            }
        }
        func send(_ payload: Data) -> Result<Data, IsolatedServiceError> {
            Result { try service.submitAndWait(operation.id, payload: payload, timeout: 5) }.mapError { $0 as? IsolatedServiceError ?? .unavailable }
        }
        let recognition = try XCTUnwrap(DocumentPreviewRequest.recognition(XCTUnwrap(pixels()), .text, reportProgress: false).encode())
        let subject = try XCTUnwrap(DocumentPreviewRequest.subject(XCTUnwrap(pixels(colorSpace: Data([0]))), nil).encode())
        XCTAssertEqual(DocumentNaturalFrame.decode(try send(pageRequest(page: 1)).get(), page: 1)?.width, 6)
        XCTAssertEqual(DocumentImageWire.decodePreview(try send(vectorRequest(svg)).get())?.width, 12)
        XCTAssertEqual(DocumentRecordWire.decodeRecognitions(try send(recognition).get())?.map(\.text), ["Telegram"])
        XCTAssertEqual(send(subject), .failure(.rejected(.unsupportedInput)))
        XCTAssertEqual(send(try vectorRequest(Data("<!DOCTYPE svg><svg/>".utf8))), .failure(.rejected(.malformedInput)))
        XCTAssertEqual(send(recognition.dropLast()), .failure(.invalidRequest))
        for request in try [pageRequest(), vectorRequest(svg), vectorRequest(svg, kind: .boundedImage), recognition, subject] {
            forged = Data([1, 2, 3])
            XCTAssertThrowsError(try send(request).get())
        }
    }

    func testMissingProvidersAreUnavailableAndMalformedRequestsAreRejected() throws {
        let providers = Providers(), pixels = try XCTUnwrap(pixels(colorSpace: Data([0])))
        let requests = try [pageRequest(), vectorRequest(svg), vectorRequest(svg, kind: .boundedImage), XCTUnwrap(DocumentPreviewRequest.recognition(pixels, .qr, reportProgress: false).encode()), XCTUnwrap(DocumentPreviewRequest.subject(pixels, nil).encode())]
        for request in requests {
            XCTAssertNil(providers.reply(to: request))
            for count in 0 ..< request.count {
                XCTAssertEqual(providers.reply(to: request.prefix(count)), Data())
            }
            XCTAssertEqual(providers.reply(to: request + Data([0])), Data())
        }
    }
}
