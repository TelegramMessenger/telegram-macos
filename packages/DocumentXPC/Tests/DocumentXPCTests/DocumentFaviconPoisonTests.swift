import XCTest
import IOSurface
import AppKit
@testable import DocumentXPC

private final class FaviconService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: FaviconService
        init(_ service: FaviconService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
    weak var connection: NSXPCConnection?
    var calls = 0
    var culprit = false
    var wallpaper = false
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {
        calls += 1
        if calls == 1 { culprit = true; connection?.invalidate() } else { reply(nil, nil) }
    }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        calls += 1
        if calls == 1 {
            culprit = true
            connection?.invalidate()
        } else {
            if wallpaper { reply(DocumentWire.encode(DocumentWallpaperResult(image: nil, metadata: nil))); return }
            reply(DocumentWire.encode(DocumentImagePreview(data: Data([255, 0, 0, 255]), width: 1, height: 1, size: CGSize(width: 1, height: 1))))
        }
    }
}

final class DocumentFaviconPoisonTests: XCTestCase {
    private enum ImageConsumer {
        case favicon
        case natural
        case sized
        case wallpaper
    }

    func testFaviconNaturalAndSizedImportsShareTerminalPoisonInBothDirections() throws {
        #if DEBUG
        let consumers: [(ImageConsumer, ImageConsumer)] = [(.favicon, .natural), (.natural, .favicon), (.favicon, .sized), (.sized, .favicon), (.wallpaper, .natural), (.natural, .wallpaper)]
        for (firstKind, nextKind) in consumers {
            for restart in [false, true] {
                let service = FaviconService()
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("poison")
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                func client() -> DocumentClient {
                    let value = DocumentClient(poisonFile: file) { FaviconService.Connection(service) }
                    value.requiresBoard = false
                    value.testCulpritMarker = { service.culprit }
                    value.backoff = 0.001
                    return value
                }
                func importer(_ kind: ImageConsumer, client: DocumentClient) -> DocumentImageImport {
                    switch kind {
                    case .favicon: return DocumentImageImport(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: false, client: client)
                    case .wallpaper: return DocumentImageImport { data, completion in
                        client.wallpaperSVG(data: data, size: CGSize(width: 64, height: 64)) { value in
                            completion(value?.image?.makeImage().map { NSImage(cgImage: $0, size: CGSize(width: 64, height: 64)) })
                        }
                    }
                    case .natural: return DocumentImageImport(client: client)
                    case .sized: return DocumentImageImport(imageSize: CGSize(width: 60, height: 60), client: client)
                    }
                }
                let first = client()
                let initial = importer(firstKind, client: first)
                let payload = Data("fatal PDF through shared AppKit parser".utf8)
                let crashed = expectation(description: "attributed crash \(firstKind)")
                initial.load(.data(payload)) { XCTAssertNil($0); crashed.fulfill() }
                wait(for: [crashed], timeout: 3)
                let subsequentClient = restart ? client() : first
                let next = importer(nextKind, client: subsequentClient)
                let denied = expectation(description: "terminal across consumers \(firstKind) to \(nextKind), restart \(restart)")
                next.load(.data(payload)) { XCTAssertNil($0); denied.fulfill() }
                wait(for: [denied], timeout: 3)
                XCTAssertEqual(service.calls, 1, "\(firstKind) to \(nextKind), restart \(restart)")
                let healthy = DocumentImageImport(imageSize: CGSize(width: 1, height: 1), client: subsequentClient)
                let recovered = expectation(description: "unrelated payload recovers")
                healthy.load(.data(Data("healthy icon".utf8))) { XCTAssertNotNil($0); recovered.fulfill() }
                wait(for: [recovered], timeout: 3)
                XCTAssertEqual(service.calls, 2)
            }
        }
        #else
        throw XCTSkip("Debug client fault injection required")
        #endif
    }

    func testArtworkAndSizedIconShareTerminalPoisonAcrossRestartAndRecover() throws {
        #if DEBUG
        for sizedFirst in [true, false] {
            let service = FaviconService()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("poison")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            func client() -> DocumentClient {
                let value = DocumentClient(poisonFile: file) { FaviconService.Connection(service) }
                value.requiresBoard = false
                value.testCulpritMarker = { service.culprit }
                value.backoff = 0.001
                return value
            }
            let first = client()
            let importer = sizedFirst ? DocumentImageImport(imageSize: CGSize(width: 60, height: 60), client: first) : DocumentImageImport(client: first)
            let crashed = expectation(description: "placeholder")
            importer.load(.data(Data("fatal artwork or icon".utf8))) { XCTAssertNil($0); crashed.fulfill() }
            wait(for: [crashed], timeout: 3)
            let restarted = client()
            let next = sizedFirst ? DocumentImageImport(client: restarted) : DocumentImageImport(imageSize: CGSize(width: 120, height: 120), client: restarted)
            let denied = expectation(description: "terminal across consumers")
            next.load(.data(Data("fatal artwork or icon".utf8))) { XCTAssertNil($0); denied.fulfill() }
            wait(for: [denied], timeout: 3)
            XCTAssertEqual(service.calls, 1)
            let healthy = DocumentImageImport(imageSize: CGSize(width: 1, height: 1), client: restarted)
            let recovered = expectation(description: "unrelated icon")
            healthy.load(.data(Data("healthy icon".utf8))) { XCTAssertNotNil($0); recovered.fulfill() }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.calls, 2)
        }
        #else
        throw XCTSkip("Debug client fault injection required")
        #endif
    }

    func testWallpaperCrashRemainsTerminalAcrossRenderMetadataAndRestart() throws {
        #if DEBUG
        let service = FaviconService()
        service.wallpaper = true
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("poison")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        func client() -> DocumentClient {
            let value = DocumentClient(poisonFile: file) { FaviconService.Connection(service) }
            value.requiresBoard = false
            value.testCulpritMarker = { service.culprit }
            value.backoff = 0.001
            return value
        }
        let first = client()
        let crashed = expectation(description: "SVG placeholder")
        first.wallpaperSVG(data: Data("fatal XML".utf8), size: CGSize(width: 400, height: 800)) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 3)
        let restarted = client()
        let denied = expectation(description: "same XML metadata is terminal")
        restarted.wallpaperSVG(data: Data("fatal XML".utf8), size: CGSize(width: 200, height: 100), render: false) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        let recovered = expectation(description: "healthy XML recovers")
        restarted.wallpaperSVG(data: Data("healthy XML".utf8), size: CGSize(width: 400, height: 800), render: false) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 3)
        XCTAssertEqual(service.calls, 2)
        #else
        throw XCTSkip("Debug client fault injection required")
        #endif
    }

    func testAttributedFaviconCrashIsTerminalAcrossSizeHintAndRestartAndOtherBytesRecover() throws {
        #if DEBUG
        let service = FaviconService()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("poison")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        func client() -> DocumentClient {
            let value = DocumentClient(poisonFile: file) { FaviconService.Connection(service) }
            value.requiresBoard = false
            value.testCulpritMarker = { service.culprit }
            value.backoff = 0.001
            return value
        }
        let first = client()
        let importer = DocumentImageImport(faviconSize: CGSize(width: 20, height: 20), scale: 2, allowSVG: false, client: first)
        let crashed = expectation(description: "placeholder")
        importer.load(.data(Data("fatal favicon".utf8))) { XCTAssertNil($0); crashed.fulfill() }
        wait(for: [crashed], timeout: 3)
        let restarted = client()
        let next = DocumentImageImport(faviconSize: CGSize(width: 40, height: 40), scale: 1, allowSVG: true, client: restarted)
        let denied = expectation(description: "terminal")
        next.load(.data(Data("fatal favicon".utf8))) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 3)
        XCTAssertEqual(service.calls, 1)
        let recovered = expectation(description: "unrelated image")
        next.load(.data(Data("healthy favicon".utf8))) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 3)
        XCTAssertEqual(service.calls, 2)
        #else
        throw XCTSkip("Debug client fault injection required")
        #endif
    }
}
