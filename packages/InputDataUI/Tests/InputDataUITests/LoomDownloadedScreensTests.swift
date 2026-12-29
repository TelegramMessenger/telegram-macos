import XCTest
import Foundation
@testable import InputDataUI
import LoomCore
import LoomUI
import LoomCompiler

final class LoomDownloadedScreensTests: XCTestCase {
    private static let bundledSource = "state title = \"bundled\"\nstate count = 0\nVStack { Text(title) }"
    private static let downloadedSource = "state title = \"downloaded\"\nstate count = 0\nVStack { Text(title); Text(\"new\") }"

    private let id = "test.downloaded"
    private var root: URL!
    private var bundle: Bundle!

    override func setUpWithError() throws {
        try super.setUpWithError()
        UITestBootstrap.install()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-downloaded-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Test.bundle/Contents/Resources/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try binary(Self.bundledSource).write(to: folder.appendingPathComponent(id + ".loomb"))
        bundle = try XCTUnwrap(Bundle(url: root.appendingPathComponent("Test.bundle", isDirectory: true)))
    }

    override func tearDown() {
        LoomDownloadedScreens.provider = nil
        LoomDownloadedScreens.report = nil
        LoomScreenSource.forgetDecodedScreens()
        try? FileManager.default.removeItem(at: root)
    }

    private func binary(_ source: String) throws -> Data {
        try LoomCompiler.compile(source, trust: .app).encoded()
    }

    private func document(_ source: String) throws -> Document {
        try Document(data: binary(source), limits: .bundled)
    }

    func testADownloadedScreenWinsOverTheBundleAndABrokenOneFallsBack() throws {
        let downloaded = try binary(Self.downloadedSource)
        let id = self.id
        LoomDownloadedScreens.provider = { $0 == id ? downloaded : nil }
        XCTAssertEqual(try LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument(), try document(Self.downloadedSource))

        LoomScreenSource.forgetDecodedScreens()
        var reports: [String] = []
        LoomDownloadedScreens.provider = { _ in Data("not bytecode".utf8) }
        LoomDownloadedScreens.report = { id, _ in reports.append(id) }
        XCTAssertEqual(try LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument(), try document(Self.bundledSource))
        XCTAssertEqual(reports, [id])
    }

    func testOpenScreensReloadInPlaceKeepingTheirStateAndGoBackWhenTheUpdateGoes() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.bundled(id: id, bundle: bundle), environment: environment)
        _ = screen.view
        screen.set("count", .int(7))
        XCTAssertEqual(screen.document, try document(Self.bundledSource))

        let downloaded = try binary(Self.downloadedSource)
        let id = self.id
        LoomDownloadedScreens.provider = { $0 == id ? downloaded : nil }
        LoomDownloadedScreens.didChange([id])
        XCTAssertEqual(screen.document, try document(Self.downloadedSource))
        XCTAssertEqual(screen.loomView?.runtime.value(of: "count"), .int(7))

        LoomDownloadedScreens.provider = nil
        LoomDownloadedScreens.didChange([id])
        XCTAssertEqual(screen.document, try document(Self.bundledSource))
        XCTAssertEqual(screen.loomView?.runtime.value(of: "count"), .int(7))
    }

    func testTheCatalogFindsScreensThatShipOnlyTheirBytecode() throws {
        let screens = LoomScreenCatalog.bundledScreens(in: root)
        XCTAssertEqual(screens.map(\.id), [id])
        XCTAssertEqual(screens.first?.url.pathExtension, "loomb")
    }

    func testScreensAreFoundThroughALinkToTheirFolder() throws {
        try Data(#"[{"id":"\#(id)"}]"#.utf8).write(to: root.appendingPathComponent("Test.bundle/Contents/Resources/Loom/screens.json"))
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("loom-link-\(UUID().uuidString)")
        try XCTSkipIf((try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)) == nil, "This account can't create links")
        defer { try? FileManager.default.removeItem(at: link) }

        XCTAssertEqual(LoomScreenCatalog.bundledScreens(in: link).map(\.id), [id])
        XCTAssertEqual(LoomScreenIndex.load(in: link)[id]?.header.id, id)
    }

    func testAScreenIsFoundInTheBundleOfEverySystem() throws {
        try Data().write(to: root.appendingPathComponent("App.dll"))
        for (name, folder) in [("Mac.bundle", "Contents/Resources/Loom"), ("Portable.resources", "Loom")] {
            let screens = root.appendingPathComponent(name).appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
            try binary(Self.bundledSource).write(to: screens.appendingPathComponent(name + ".loomb"))
            try Data(#"[{"id":"\#(name)"}]"#.utf8).write(to: screens.appendingPathComponent("screens.json"))
            let found = try XCTUnwrap(LoomScreenIndex.load(in: root)[name]?.bundle, name)
            XCTAssertEqual(try LoomScreenSource.bundled(id: name, bundle: XCTUnwrap(Bundle(url: found))).bundledDocument(), try document(Self.bundledSource), name)
        }
    }

    func testAPageOfAnyPackageIsFoundFromAScreenOfAnotherBundle() throws {
        let near = LoomScreenSource.bundled(id: id, bundle: bundle)
        let screens = LoomScreenCatalog.bundledScreens(in: LoomScreenIndex.folder)
        XCTAssertTrue(screens.contains { $0.id == "ui.modal.footer" })
        for screen in screens {
            let found = try XCTUnwrap(LoomScreens.pageSource(screen.id, near: near), screen.id)
            XCTAssertFalse(found.downloaded, screen.id)
            XCTAssertNoThrow(try found.0.bundledDocument(), screen.id)
        }
        XCTAssertNil(LoomScreens.pageSource("test.nowhere", near: near))
    }
}
