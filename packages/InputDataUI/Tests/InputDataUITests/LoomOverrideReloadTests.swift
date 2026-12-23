import XCTest
import Foundation
import LoomAppKit; import FoundationUtils; import Colors
@testable import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

final class LoomOverrideReloadTests: XCTestCase {
    private final class Compiles {
        private let lock = NSLock()
        private var main = 0
        private var background = 0
        func record() {
            lock.lock()
            if Thread.isMainThread { main += 1 } else { background += 1 }
            lock.unlock()
        }
        var counts: (main: Int, background: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (main, background)
        }
    }

    private var directory: URL!
    private var savedCompile: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!
    private let compiles = Compiles()
    private let bundledSource = "bundled-\(UUID().uuidString)"

    override func setUp() {
        super.setUp()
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
                compiles.record()
                document.title = source
            }
            return (document, [:])
        }
    }

    override func tearDown() {
        LoomCompilation.compile = savedCompile
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func environment() -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: directory, overrideTrust: .app) { LoomUIContext(theme: .light, localize: { $0 }) }
    }

    private func writeOverride(_ text: String) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent("test.reload.loom"), options: .atomic)
    }

    private func wait(_ timeout: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testOpeningAScreenWithAnOverrideDoesNoMainThreadCompileAndEditsReloadLive() throws {
        try writeOverride("first")
        let environment = environment()
        let watcher = LoomOverrideWatcher.shared(directory)
        _ = watcher.scans
        XCTAssertEqual(compiles.counts.main, 0)
        XCTAssertEqual(compiles.counts.background, 1, "the shared watcher compiles the present override off the main thread")

        let first = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        let second = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        XCTAssertEqual(first.document.title, "first")
        XCTAssertEqual(second.document.title, "first")
        XCTAssertEqual(compiles.counts.main, 0, "opening screens with an unchanged override compiles nothing on the main thread")
        let defaultTemplatePath = directory.appendingPathComponent("test.reload.default.loom").path
        wait { FileManager.default.fileExists(atPath: defaultTemplatePath) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: defaultTemplatePath))

        _ = first.view
        try writeOverride("second")
        wait { first.document.title == "second" && second.document.title == "second" }
        XCTAssertEqual(first.document.title, "second", "a loaded screen outside any navigation reloads")
        XCTAssertEqual(second.document.title, "second", "a screen whose view never loaded reloads too")
        XCTAssertEqual(first.origin, .override(directory.appendingPathComponent("test.reload.loom")))
        XCTAssertEqual(compiles.counts.main, 0)
        XCTAssertEqual(compiles.counts.background, 2, "two screens share one compile of the new content")

        let third = try LoomScreenController(.screen(id: "test.reload", bundled: bundledSource), environment: environment)
        XCTAssertEqual(third.document.title, "second")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(compiles.counts.main, 0, "writing the default template on open does not recompile")
        XCTAssertEqual(compiles.counts.background, 2)
    }
}
