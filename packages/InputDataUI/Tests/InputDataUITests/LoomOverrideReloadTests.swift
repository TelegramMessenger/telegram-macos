import XCTest
import Foundation

@testable import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler
import SwiftSignalKit

final class LoomOverrideReloadTests: XCTestCase {
    private var directory: URL!
    private var savedCompile: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!
    private let compiles = Atomic<(main: Int, background: Int)>(value: (0, 0))
    private let bundledSource = "bundled-\(UUID().uuidString)"

    override func setUp() {
        UITestBootstrap.install()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-reload-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        savedCompile = LoomCompilation.compile
        let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/InputDataUI/Loom/input.options.loomb")
        let base = try! Document(data: try LoomScreenBuild.binary(at: binary, profile: .telegram))
        let compiles = self.compiles
        let bundledSource = self.bundledSource
        LoomCompilation.compile = { source, _, _, _ in
            var document = base
            if source != bundledSource {
                _ = compiles.modify { Thread.isMainThread ? ($0.main + 1, $0.background) : ($0.main, $0.background + 1) }
                document.title = source
            }
            return (document, [:])
        }
    }

    override func tearDown() {
        LoomCompilation.compile = savedCompile
        try? FileManager.default.removeItem(at: directory)
    }

    private func environment() -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: directory, overrideTrust: .app) { LoomUIContext(theme: .light, localize: { $0 }) }
    }

    private func writeOverride(_ text: String) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent("test.reload.loom"), options: .atomic)
    }

    func testOpeningAScreenWithAnOverrideDoesNoMainThreadCompileAndEditsReloadLive() throws {
        try writeOverride("first")
        let environment = environment()
        let watcher = LoomOverrideWatcher.shared(directory)
        _ = watcher.scans
        XCTAssertEqual(compiles.with { $0 }.main, 0)
        XCTAssertEqual(compiles.with { $0 }.background, 1, "the shared watcher compiles the present override off the main thread")

        let first = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        let second = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        XCTAssertEqual(first.document.title, "first")
        XCTAssertEqual(second.document.title, "first")
        XCTAssertEqual(compiles.with { $0 }.main, 0, "opening screens with an unchanged override compiles nothing on the main thread")
        let defaultTemplatePath = directory.appendingPathComponent("test.reload.default.loom").path
        wait { FileManager.default.fileExists(atPath: defaultTemplatePath) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: defaultTemplatePath))

        _ = first.view
        let opened = try XCTUnwrap(first.platformView), slot = try XCTUnwrap(first.document.state.first).name
        XCTAssertNil(first.loomView)
        first.set(slot, .string("kept"))
        try writeOverride("second")
        wait { first.document.title == "second" && second.document.title == "second" }
        XCTAssertEqual(first.document.title, "second", "a loaded screen outside any navigation reloads")
        XCTAssertEqual(second.document.title, "second", "a screen whose view never loaded reloads too")
        XCTAssertNil(opened.superview, "a direct page is opened again with the changed document")
        XCTAssertTrue(first.platformView?.superview === first.view)
        XCTAssertEqual(first.slotValue(slot), .string("kept"))
        XCTAssertEqual(first.origin, .override(directory.appendingPathComponent("test.reload.loom")))
        XCTAssertEqual(compiles.with { $0 }.main, 0)
        XCTAssertEqual(compiles.with { $0 }.background, 2, "two screens share one compile of the new content")

        let third = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        XCTAssertEqual(third.document.title, "second")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(compiles.with { $0 }.main, 0, "writing the default template on open does not recompile")
        XCTAssertEqual(compiles.with { $0 }.background, 2)
    }
}
