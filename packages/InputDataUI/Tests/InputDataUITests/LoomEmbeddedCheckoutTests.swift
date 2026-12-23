#if DEBUG
import Foundation
import XCTest
import LoomCore
import LoomTools
import LoomUI
@testable import InputDataUI

final class LoomEmbeddedCheckoutTests: XCTestCase {
    private let id = "embedded.stack"
    private let stackSource = """
    import "./embedded.part.loom"
    state selection = 0
    ZStack { Part() }
    """
    private var root: URL!
    private var folder: URL!
    private var savedCompile: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!
    private var savedCompileWithModules: ((String, String?, LoomLibraries?, LoomTrust, LoomModuleResolver?, String?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))?
    private var savedLiveDocuments: (revisions: LoomLiveRevisions, register: (String, URL) -> Void)?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        root = caches.appendingPathComponent("loom-embedded-checkout-\(UUID().uuidString)")
        folder = root.appendingPathComponent("packages/Demo/Sources/Demo/Loom")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedCompile = LoomCompilation.compile
        savedCompileWithModules = LoomCompilation.compileWithModules
        savedLiveDocuments = LoomScreenSource.liveDocuments
        LoomCompilation.compile = { _, _, _, _ in
            throw LoomCompilation.Failure(message: "the Loom compiler service stopped", transient: true)
        }
        LoomCompilation.compileWithModules = { _, _, _, _, _, _ in
            throw LoomCompilation.Failure(message: "the Loom compiler service stopped", transient: true)
        }
    }

    override func tearDown() {
        LoomScreenSource.liveDocuments = savedLiveDocuments
        LoomCompilation.compile = savedCompile
        LoomCompilation.compileWithModules = savedCompileWithModules
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func writePart(_ text: String) throws {
        try Data("component Part() { Text(\"\(text)\").id(\"label\") }".utf8).write(to: folder.appendingPathComponent("embedded.part.loom"))
    }

    private func compiled() throws -> Document {
        let file = folder.appendingPathComponent("\(id).loom")
        let document = try LoomCompilation.inProcess(stackSource, prelude: "", libraries: .standard, trust: .app,
                                                     modules: LoomModules.fileResolver(root: folder), sourceID: file.path).document
        return try Document(data: document.encoded(), limits: .bundled)
    }

    private func label(_ screen: LoomEmbeddedScreen) -> String? {
        screen.view.updateNow()
        return screen.view.element(id: "label")?.style.text
    }

    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testEditOfAnImportedPartReachesABundledEmbeddedScreenWhenTheCompileServiceCannotRun() throws {
        try writePart("bundled")
        try Data(stackSource.utf8).write(to: folder.appendingPathComponent("\(id).loom"))
        let bundled = try compiled()
        let bundle = try LoomTestFixtures.bundle(at: root.appendingPathComponent("Demo.bundle"), id: id, binary: bundled.encoded(), source: stackSource)
        let registry = LoomLiveRegistry(root: root, prelude: "", libraries: .standard, tooling: LoomHostTooling(sourceDirectories: ["packages"]))
        LoomScreenSource.liveDocuments = (registry.revisions, registry.register)
        let environment = LoomUIEnvironment(overrides: nil, overrideTrust: .untrusted) { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: id, bundle: bundle), environment: environment, account: nil, frame: CGRect(x: 0, y: 0, width: 320, height: 60)))
        XCTAssertEqual(label(screen), "bundled")
        waitUntil { registry.revisions.snapshot(for: id)?.document != nil }
        screen.view.runtime.set("selection", .int(42))

        try writePart("checkout")
        waitUntil { label(screen) == "checkout" }
        XCTAssertEqual(label(screen), "checkout")
        XCTAssertEqual(screen.view.runtime.value(of: "selection"), .int(42))
        withExtendedLifetime(registry) {}
    }
}
#endif
