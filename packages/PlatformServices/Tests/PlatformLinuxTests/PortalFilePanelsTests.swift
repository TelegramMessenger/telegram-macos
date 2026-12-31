import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PortalFilePanelsTests: XCTestCase {
    private var opened: [(request: PlatformOpenPanelRequest, host: PlatformPanelHost, panel: DesktopFilePanel<[URL]>)] = []
    private lazy var panels = DesktopFilePanels(deliver: { $0() }, mimeType: { $0 }, filenameExtension: { $0 }) { [weak self] request, host, panel in
        self?.opened.append((request, host, panel))
    }

    #if !os(Windows)
    func testPhotoSelectionImportsOrderedMediaAndKeepsTheOnesPastTheLimit() throws {
        let folder = temporaryFolder()
        let sources = ["мой кадр.JPG", "clip.mov", "a.M4V", "b.mkv", "c.WebM", "d.avi", "e.3gp"].map { folder.appendingPathComponent($0) }
        for (index, url) in sources.enumerated() { try Data([UInt8(index)]).write(to: url) }
        let extra = folder.appendingPathComponent("extra.png")
        try Data([99]).write(to: extra)

        var photos: [PlatformPhoto] = []
        let window = NSObject()
        _ = try XCTUnwrap((panels as PlatformFilePanels).choosePhotos(limit: sources.count + 1, in: window) { photos = $0 })
        let open = try XCTUnwrap(opened.last)
        if case let .sheet(parent) = open.host { XCTAssertTrue(parent === window) } else { XCTFail("Expected sheet host") }
        XCTAssertTrue(open.request.allowsMultipleSelection)
        XCTAssertEqual(open.request.allowedContentTypeIdentifiers, ["public.image", "public.movie"])
        let selection = [folder.appendingPathComponent("skip.pdf")] + sources + [extra]
        open.panel.complete(.chosen(selection))
        XCTAssertEqual(photos.count, selection.count)
        XCTAssertNil(photos.removeFirst().copy(into: folder) { XCTAssertNil($0) })
        for (index, (photo, source)) in zip(photos, sources).enumerated() {
            let expected = Data([UInt8(index)])
            let copied = expectation(description: source.lastPathComponent)
            _ = photo.copy(into: folder) { url in
                defer { copied.fulfill() }
                guard let url else { return XCTFail("Missing copy") }
                XCTAssertNotEqual(url, source)
                XCTAssertEqual(url.pathExtension, source.pathExtension)
                XCTAssertEqual(try? Data(contentsOf: url), expected)
            }
            wait(for: [copied], timeout: 5)
            XCTAssertEqual(try Data(contentsOf: source), expected)
        }
    }

    func testALinkedPhotoCopiesItsFileAndAFolderIsRefused() throws {
        let folder = temporaryFolder()
        let named = folder.appendingPathComponent("folder.png")
        try FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("source.jpg"), link = folder.appendingPathComponent("link.jpg")
        try Data([7]).write(to: source)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        var photos: [PlatformPhoto] = []
        _ = panels.choosePhotos(limit: 0, in: NSObject()) { photos = $0 }
        opened.last?.panel.complete(.chosen([link, named]))
        XCTAssertEqual(photos.count, 2)
        var copies: [URL?] = []
        for photo in photos {
            let copied = expectation(description: "copy")
            _ = photo.copy(into: folder) { copies.append($0); copied.fulfill() }
            wait(for: [copied], timeout: 5)
        }
        let copy = try XCTUnwrap(copies.first ?? nil)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try Data(contentsOf: copy), Data([7]))
        XCTAssertNil(try XCTUnwrap(copies.last))
    }
    #endif

    func testTypeQueriesReachTheLookups() {
        let service: PlatformFilePanels = DesktopFilePanels(deliver: { $0() }, mimeType: { $0 + "/type" }, filenameExtension: { $0 + ".ext" }) { _, _, _ in }
        XCTAssertEqual(service.mimeType(forExtension: "a"), "a/type")
        XCTAssertEqual(service.filenameExtension(forMIMEType: "b"), "b.ext")
    }
}
