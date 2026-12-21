import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import LoomPlugins

private final class RecordingHapticPerformer: LoomHapticPerformer {
    var kinds: [LoomHapticKind] = []
    func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming) { kinds.append(kind) }
}

final class PluginHapticTests: XCTestCase {
    func testPluginHapticsRequireDirectInputRespectRateLimitsAndPinBudget() throws {
        _ = NSApplication.shared
        let performer = RecordingHapticPerformer()
        let saved = LoomHaptics.performer
        LoomHaptics.performer = performer
        LoomHaptics.presentedOverride = true
        defer { LoomHaptics.performer = saved; LoomHaptics.presentedOverride = nil }

        let source = """
        import haptic
        state context = [:]
        on harvest() { haptic.tap("generic") }
        on levelUp() { haptic.tap("levelChange") }
        on spam() { for i in range(20) { haptic.tap("alignment") } }
        Text("Haptics")
        """
        let package = try LoomPluginPackage(files: pluginFixtureFiles(id: "org.example.haptics", name: "Haptics", source: source, engine: "1.6.0"))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-haptics-"))
        try registry.install(registry.prepare(package), consent: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let session = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertEqual(view.hapticBudget, .plugin)
        view.trust = .app
        XCTAssertEqual(view.hapticBudget, .plugin)

        view.handle("levelUp")
        XCTAssertEqual(performer.kinds, [])
        view.handle("harvest", directInput: true)
        view.handle("levelUp")
        XCTAssertEqual(performer.kinds, [.generic, .levelChange])
        LoomHaptics.presentedOverride = false
        view.handle("harvest", directInput: true)
        XCTAssertEqual(performer.kinds, [.generic, .levelChange])
        LoomHaptics.presentedOverride = true
        view.handle("spam", directInput: true)
        XCTAssertEqual(performer.kinds.count, 2 + LoomHapticBudget.plugin.callsPerAction)
        for _ in 0..<10 { view.handle("harvest", directInput: true) }
        XCTAssertEqual(performer.kinds.count, LoomHapticBudget.plugin.tapsPerSecond)
    }
}
