import AppKit
import LoomCore
import LoomStore
import LoomUI
import XCTest
@testable import LoomPlugins

private final class RecordingHapticPerformer: LoomHapticPerformer {
    var kinds: [LoomHapticKind] = []

    func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        kinds.append(kind)
    }
}

final class PluginHapticTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let performer = RecordingHapticPerformer()
    private var savedPerformer: LoomHapticPerformer?

    private let source = """
    import haptic
    state context = [:]
    state level = 1
    on harvest() { haptic.tap("generic") }
    on levelUp() { level += 1; haptic.tap("levelChange") }
    on spam() { for i in range(20) { haptic.tap("alignment") } }
    Text("Level \\(level)")
    """

    override func setUp() {
        super.setUp()
        savedPerformer = LoomHaptics.performer
        LoomHaptics.performer = performer
        LoomHaptics.presentedOverride = true
    }

    override func tearDown() {
        if let savedPerformer { LoomHaptics.performer = savedPerformer }
        LoomHaptics.presentedOverride = nil
        super.tearDown()
    }

    private func files() throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": "org.example.haptics", "name": "Haptics", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.6.0", "documents": ["main": "documents/main.loom"], "permissions": [] as [JSON],
            "extensions": [["id": "settings", "point": "settings", "document": "main", "title": "Haptics"]]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-haptics-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func view() throws -> LoomView {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files())
        XCTAssertNoThrow(try LoomPluginEngine.check(package))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return view
    }

    func testPluginViewsFeelHapticsOnlyAsTheResultOfAUserAction() throws {
        let view = try view()
        XCTAssertEqual(view.hapticBudget, .plugin)
        view.handle("levelUp")
        XCTAssertEqual(performer.kinds, [], "no click, key or command yet")
        view.handle("harvest", directInput: true)
        view.handle("levelUp")
        XCTAssertEqual(performer.kinds, [.generic, .levelChange], "a level-up the harvest click caused still plays")
        LoomHaptics.presentedOverride = false
        view.handle("harvest", directInput: true)
        XCTAssertEqual(performer.kinds, [.generic, .levelChange], "nothing plays while the page is hidden or Telegram is inactive")
    }

    func testPluginHapticsAreRateLimited() throws {
        let view = try view()
        view.handle("spam", directInput: true)
        XCTAssertEqual(performer.kinds.count, LoomHapticBudget.plugin.callsPerAction)
        for _ in 0..<10 { view.handle("harvest", directInput: true) }
        XCTAssertEqual(performer.kinds.count, LoomHapticBudget.plugin.tapsPerSecond)
    }

    func testAnAppTrustViewStillGetsThePluginBudget() throws {
        let view = try view()
        view.trust = .app
        XCTAssertEqual(view.hapticBudget, .plugin, "the session pins the add-on budget whatever the package trust")
    }
}
