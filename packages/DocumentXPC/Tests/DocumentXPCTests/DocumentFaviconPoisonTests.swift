import XCTest
import IOSurface
import AppKit
@testable import DocumentXPC

private final class FaviconService: FakeDocumentService {
    var calls = 0
    var wallpaper = false

    override func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {
        calls += 1
        if calls == 1 { markCulpritAndInvalidate() } else { reply(nil, nil) }
    }

    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        calls += 1
        if calls == 1 { markCulpritAndInvalidate() }
        else if wallpaper { reply(DocumentWire.encode(DocumentWallpaperResult(image: nil, metadata: nil))) }
        else { reply(DocumentWire.encode(DocumentImagePreview(data: Data([255, 0, 0, 255]), width: 1, height: 1, size: CGSize(width: 1, height: 1)))) }
    }
}

final class DocumentFaviconPoisonTests: XCTestCase {
    private enum ImageConsumer { case favicon, natural, wallpaper }

    private func client(_ service: FaviconService, file: URL) throws -> DocumentClient {
        #if DEBUG
        let value = try makeTestClient(service: service, poisonFile: file)
        value.backoff = 0.001
        return value
        #else
        throw XCTSkip("Debug client fault injection required")
        #endif
    }

    private func importer(_ kind: ImageConsumer, client: DocumentClient) -> DocumentImageImport<NSImage> {
        switch kind {
        case .favicon: return DocumentImageImport(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: false, client: client)
        case .wallpaper: return DocumentImageImport { data, completion in
            client.wallpaperSVG(data: data, size: CGSize(width: 64, height: 64)) { completion($0?.image?.makeImage().map { NSImage(cgImage: $0, size: CGSize(width: 64, height: 64)) }) }
        }
        case .natural: return DocumentImageImport { data, completion in
            client.renderPDFNatural(data: data, includeText: false) { completion($0.map { NSImage(cgImage: $0.image, size: $0.imageSize) }) }
        }
        }
    }

    func testFaviconNaturalAndWallpaperImportsShareTerminalPoisonAcrossConsumersAndRestarts() throws {
        let consumers: [(ImageConsumer, ImageConsumer)] = [(.favicon, .natural), (.natural, .favicon), (.wallpaper, .natural), (.natural, .wallpaper)]
        for (firstKind, nextKind) in consumers {
            for restart in [false, true] {
                let service = FaviconService()
                let file = try makeTempPoisonFile(prefix: "favicon-poison")
                let first = try client(service, file: file)
                let initial = importer(firstKind, client: first)
                let payload = Data("fatal PDF through shared AppKit parser".utf8)
                XCTAssertNil(awaitCallback(timeout: 3) { initial.load(.data(payload), completion: $0) })
                let subsequent = restart ? try client(service, file: file) : first
                let next = importer(nextKind, client: subsequent)
                XCTAssertNil(awaitCallback(timeout: 3) { next.load(.data(payload), completion: $0) })
                XCTAssertEqual(service.calls, 1)
                let healthy = DocumentImageImport(faviconSize: CGSize(width: 1, height: 1), scale: 1, allowSVG: false, client: subsequent)
                XCTAssertNotNil(awaitCallback(timeout: 3) { healthy.load(.data(Data("healthy icon".utf8)), completion: $0) })
                XCTAssertEqual(service.calls, 2)
            }
        }

        let wallSvc = FaviconService(); wallSvc.wallpaper = true
        let wallFile = try makeTempPoisonFile(prefix: "wallpaper-poison")
        let wallFirst = try client(wallSvc, file: wallFile)
        XCTAssertNil(awaitCallback(timeout: 3) { wallFirst.wallpaperSVG(data: Data("fatal XML".utf8), size: CGSize(width: 400, height: 800), completion: $0) })
        let wallNext = try client(wallSvc, file: wallFile)
        XCTAssertNil(awaitCallback(timeout: 3) { wallNext.wallpaperSVG(data: Data("fatal XML".utf8), size: CGSize(width: 200, height: 100), render: false, completion: $0) })
        XCTAssertEqual(wallSvc.calls, 1)
        XCTAssertNotNil(awaitCallback(timeout: 3) { wallNext.wallpaperSVG(data: Data("healthy XML".utf8), size: CGSize(width: 400, height: 800), render: false, completion: $0) })
        XCTAssertEqual(wallSvc.calls, 2)

        let sizeSvc = FaviconService()
        let sizeFile = try makeTempPoisonFile(prefix: "favicon-size-poison")
        let imp1 = DocumentImageImport(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: false, client: try client(sizeSvc, file: sizeFile))
        XCTAssertNil(awaitCallback(timeout: 3) { imp1.load(.data(Data("fatal favicon".utf8)), completion: $0) })
        let imp2 = DocumentImageImport(faviconSize: CGSize(width: 40, height: 40), scale: 1, allowSVG: true, client: try client(sizeSvc, file: sizeFile))
        XCTAssertNil(awaitCallback(timeout: 3) { imp2.load(.data(Data("fatal favicon".utf8)), completion: $0) })
        XCTAssertEqual(sizeSvc.calls, 1)
        XCTAssertNotNil(awaitCallback(timeout: 3) { imp2.load(.data(Data("healthy favicon".utf8)), completion: $0) })
        XCTAssertEqual(sizeSvc.calls, 2)
    }
}
