import DocumentImportCore
import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentPreviewDispatcherTests: XCTestCase {
    private final class Surface {
        let layout: DocumentSurfaceLayout
        init(row: Int = 4, bytes: Int = 4) {
            layout = DocumentSurfaceLayout(width: 1, height: 1, pixelBytes: 4, bytesPerRow: row, allocationSize: bytes, planeCount: 0, pixelFormat: 0x52474241)
        }
    }

    private let size = CGSize(width: 1, height: 1)
    private let svg = Data(#"<?xml version="1.0" encoding="utf-8"?><svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"><rect width="1" height="1"/></svg>"#.utf8)
    private let pixel = Data([0, 0, 0, 255])
    private let recognition = DocumentRequestKind.recognize(.textAndQR, reportsProgress: true)
    private var dispatcher = DocumentPreviewDispatcher<Surface>(layout: { $0.layout })

    private func input(_ data: Data) throws -> Data {
        try XCTUnwrap(DocumentImageWire.encode(DocumentFaviconInput(data: data, size: size, scale: 1, allowSVG: true)))
    }

    private func rejected(_ reply: DocumentPreviewReply<Surface>, file: StaticString = #filePath, line: UInt = #line) {
        guard case .malformedInput = reply else { return XCTFail("Expected a malformed input reply", file: file, line: line) }
    }

    func testVectorAndWallpaperUseTheBoundedWireFormats() throws {
        let image = DocumentImagePreview(data: pixel, width: 1, height: 1, size: size)
        dispatcher.favicon = { [size] input, target in
            XCTAssertEqual(target, size)
            return input.allowSVG && DocumentSVGPreflight.isAcceptable(input.data) ? image : nil
        }
        let request = DocumentRequestKind.native(.sizedImage)
        let bytes = try input(svg)
        guard case let .bytes(result) = dispatcher.reply(to: request, data: bytes) else { return XCTFail() }
        XCTAssertEqual(DocumentImageWire.decodePreview(result)?.data, pixel)
        rejected(dispatcher.reply(to: request, data: bytes.dropLast()))
        for xml in ["<?xml", "<?xml encoding='utf-16'?><svg/>", "<!DOCTYPE svg><svg/>", "<!ENTITY x 'y'>", "<sv\0g/>"] {
            rejected(dispatcher.reply(to: request, data: try input(Data(xml.utf8))))
        }
        XCTAssertFalse(DocumentSVGPreflight.isAcceptable(Data([0xff])))
        XCTAssertTrue(DocumentSVGPreflight.isAcceptable(Data("<!DOCTYPE svg><svg/>".utf8), allowsDoctype: true))
        XCTAssertFalse(DocumentSVGPreflight.isAcceptable(Data("<!DOCTYPE svg [<!ENTITY x 'y'>]><svg/>".utf8), allowsDoctype: true))
        dispatcher.favicon = { [size] _, _ in DocumentImagePreview(data: Data(count: 3), width: 1, height: 1, size: size) }
        rejected(dispatcher.reply(to: request, data: bytes))

        let wallpaper = DocumentWallpaperInput(data: svg, size: size, pattern: image, render: true)
        let payload = try XCTUnwrap(DocumentWallpaperWire.encode(wallpaper))
        dispatcher.wallpaper = { DocumentWallpaperResult(image: $0.pattern, metadata: nil) }
        guard case let .bytes(wall) = dispatcher.reply(to: .native(.wallpaper), data: payload) else { return XCTFail() }
        XCTAssertEqual(DocumentWallpaperWire.decodeResult(wall)?.image?.data, pixel)
        rejected(dispatcher.reply(to: .native(.wallpaper), data: payload.dropLast()))
    }

    func testPreparedCommandsAndPageBounds() throws {
        let header = Data([1, 0, 0, 0, 1, 0, 0, 0])
        let truncated = header + [6, 0, 0]
        var checked = false
        dispatcher.preparedSVG = (validate: { data in
            checked = true
            XCTAssertEqual(data, truncated)
            return false
        }, render: { _ in
            XCTFail()
            return nil
        })
        rejected(dispatcher.reply(to: .native(.preparedSVG), data: try input(truncated)))
        XCTAssertTrue(checked)
        let pdf = Data("%PDF-1.7\n".utf8)
        dispatcher.receivedPDF = { bytes, reject in
            XCTAssertEqual(bytes, pdf)
            reject()
            return nil
        }
        rejected(dispatcher.reply(to: .receivedPDF, data: svg))
        rejected(dispatcher.reply(to: .receivedPDF, data: pdf))
        let metadata = DocumentPDFMetadata(text: "two", pageCount: 2, pageSize: size)
        let encoded = try XCTUnwrap(DocumentRasterFrame.encode(metadata: metadata, bits: 8, pixelBits: 32, info: 1, color: 0, profile: Data()))
        dispatcher.receivedPDF = { _, _ in (encoded, Surface(), 1) }
        guard case .picture = dispatcher.reply(to: .receivedPDF, data: pdf) else { return XCTFail() }
        dispatcher.receivedPDF = { _, _ in (encoded, Surface(bytes: 3), 1) }
        rejected(dispatcher.reply(to: .receivedPDF, data: pdf))
        let frame = try XCTUnwrap(DocumentNaturalFrame.encode(metadata)) + pixel
        dispatcher.naturalPDF = { _, page, wantsText in
            XCTAssertGreaterThanOrEqual(page, 1)
            XCTAssertTrue(wantsText)
            return frame
        }
        let page = DocumentRequestKind.naturalPDF(page: 1, includeText: true)
        guard case let .bytes(reply) = dispatcher.reply(to: page, data: pdf) else { return XCTFail() }
        XCTAssertEqual(DocumentNaturalFrame.decode(reply)?.metadata.text, "two")
        rejected(dispatcher.reply(to: .naturalPDF(page: -1, includeText: true), data: pdf))
        rejected(dispatcher.reply(to: .naturalPDF(page: 2, includeText: true), data: pdf))
        dispatcher.boundedImage = { _ in frame.dropLast() }
        rejected(dispatcher.reply(to: .native(.boundedImage), data: try input(svg)))
    }

    func testRecognitionChecksPixelsProgressAndObservations() throws {
        let item = DocumentRecognition(kind: .text, text: "hello", topLeft: .zero, topRight: CGPoint(x: 1, y: 0),
                                       bottomLeft: CGPoint(x: 0, y: 1), bottomRight: CGPoint(x: 1, y: 1), boundingBox: CGRect(origin: .zero, size: size))
        var calls = 0, fractions: [Double] = []
        dispatcher.recognize = { _, mode, progress, _ in
            calls += 1
            XCTAssertEqual(mode, .textAndQR)
            progress?(.nan)
            progress?(0)
            progress?(1)
            return [item]
        }
        rejected(dispatcher.reply(to: recognition, surface: Surface(bytes: 3)))
        rejected(dispatcher.reply(to: recognition, surface: Surface(row: 3)))
        let result = dispatcher.reply(to: recognition, surface: Surface(), progress: { fractions.append($0) })
        guard case let .bytes(bytes) = result else { return XCTFail() }
        XCTAssertEqual(DocumentRecordWire.decodeRecognitions(bytes)?.first?.text, "hello")
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(fractions, [0, 1])
        dispatcher.recognize = { _, _, progress, _ in
            XCTAssertNil(progress)
            return Array(repeating: item, count: DocumentLimits.maximumObservations + 1)
        }
        rejected(dispatcher.reply(to: .recognize(.qr, reportsProgress: false), surface: Surface(), progress: { _ in XCTFail() }))
    }

    func testUnavailableProvidersAndSubjectBounds() throws {
        let surface = Surface()
        guard case .unavailable = dispatcher.reply(to: recognition, surface: surface),
              case .unavailable = dispatcher.reply(to: .receivedPDF, data: Data("%PDF".utf8)),
              case .unavailable = dispatcher.reply(to: .native(.favicon), data: try input(svg)),
              case .unavailable = dispatcher.reply(to: .liftSubject(nil), data: pixel, surface: surface) else { return XCTFail() }
        let point = CGPoint(x: 0.25, y: 0.5)
        let data = try XCTUnwrap(DocumentRecordWire.encode(DocumentSubject(width: 1, height: 1, rect: CGRect(origin: .zero, size: size))))
        dispatcher.liftSubject = { _, _, requested, _ in
            XCTAssertEqual(requested, point)
            return (data, Surface())
        }
        rejected(dispatcher.reply(to: .liftSubject(CGPoint(x: CGFloat.nan, y: 0)), data: pixel, surface: surface))
        guard case let .picture(metadata, _) = dispatcher.reply(to: .liftSubject(point), data: pixel, surface: surface) else { return XCTFail() }
        XCTAssertEqual(metadata, data)
        dispatcher.liftSubject = { _, _, _, _ in (data, Surface(bytes: 3)) }
        rejected(dispatcher.reply(to: .liftSubject(point), data: pixel, surface: surface))
        dispatcher.liftSubject = { _, _, _, _ in (Data(), nil) }
        guard case .empty = dispatcher.reply(to: .liftSubject(nil), data: pixel, surface: surface) else { return XCTFail() }
    }

    func testCancellationDropsLateRepliesAndReleasesTheInput() {
        var action: (() -> Void)?
        var cancelled = false
        weak var retained: Surface?
        dispatcher.recognize = { buffer, _, progress, register in
            retained = buffer
            register([{ XCTAssertTrue(buffer === retained) }])
            cancelled = true
            XCTAssertNotNil(action)
            action?()
            progress?(1)
            return []
        }
        let result = dispatcher.reply(to: recognition, surface: Surface(), progress: { _ in XCTFail() },
                                      isCancelled: { cancelled }, whenCancelled: { action = $0 })
        guard case .cancelled = result else { return XCTFail() }
        XCTAssertNil(action)
        XCTAssertNil(retained)
        dispatcher.recognize = { _, _, _, _ in XCTFail(); return [] }
        guard case .cancelled = dispatcher.reply(to: recognition, surface: Surface(), isCancelled: { true }) else { return XCTFail() }
    }
}
