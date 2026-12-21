import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class DatabaseUpgradeFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "dismissal waits 0.2 s, then fades the whole overlay as one group to 0 over 0.35 s easeIn while the content scales to 1.06 about the centre and lifts 10 pt (OpmizeDatabaseView.dismiss): the document animates the root and the content with dismissMotion",
        "Reduce Motion keeps the fade and skips the scale and the lift",
        "the overlay is one VoiceOver progress element labelled with the title whose value is the rounded percent while it is positive, otherwise the paragraph and the keep-open text",
        "the host removes the overlay when the document emits dismissed (0.55 s after dismiss), with a 0.8 s fallback",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var events: [String] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append(name) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func makeRuntime(reduceMotion: Bool = false) throws -> (LoomRuntime, Sink) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/passcode.database-upgrade.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let environment = DefaultEnvironment(strings: [
            "Telegram.UpgradeDatabase.Title": "Optimizing Database",
            "Telegram.UpgradeDatabase.Text": "Telegram needs to optimize its database.",
            "Opmize.DatabaseView.KeepOpen": "Keep Telegram open.",
        ])
        LoomStandardLibrary.reduceMotionOverride = reduceMotion
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        let sink = Sink()
        runtime.delegate = sink
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, sink)
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    override func tearDown() {
        LoomStandardLibrary.reduceMotionOverride = nil
        LoomActionTimers.scheduleFactory = nil
        super.tearDown()
    }

    func testTheOverlayIsAtRestBeforeItDismisses() throws {
        let (runtime, _) = try makeRuntime()
        let content = try XCTUnwrap(find(runtime, "content"))
        XCTAssertEqual(content.style.opacity, 1)
        XCTAssertEqual(content.style.scale, 1)
        XCTAssertEqual(content.style.offsetY, 0)
        XCTAssertEqual(content.style.animation, 0)
        let overlay = try XCTUnwrap(find(runtime, "upgrade"))
        XCTAssertEqual(overlay.style.opacity, 1)
        XCTAssertEqual(overlay.style.animation, 0)
    }

    func testDismissFadesTheBackdropAndLiftsTheContentAfterTheDelay() throws {
        let (runtime, _) = try makeRuntime()
        XCTAssertTrue(runtime.handle("dismiss"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "dismissing"), .bool(true))
        let content = try XCTUnwrap(find(runtime, "content"))
        XCTAssertEqual(content.style.opacity, 1)
        XCTAssertEqual(content.style.scale, 1.06, accuracy: 0.0001)
        XCTAssertEqual(content.style.offsetY, -10.6, accuracy: 0.0001)
        XCTAssertEqual(content.style.animation, 0.35, accuracy: 0.0001)
        let curve = try XCTUnwrap(content.style.animationCurve)
        XCTAssertEqual(curve.kind, .timing("easeIn"))
        XCTAssertEqual(curve.duration, 0.35, accuracy: 0.0001)
        XCTAssertEqual(curve.delay, 0.2, accuracy: 0.0001)
        let overlay = try XCTUnwrap(find(runtime, "upgrade"))
        XCTAssertEqual(overlay.style.opacity, 0)
        XCTAssertEqual(overlay.style.animationCurve, curve)
    }

    func testReduceMotionKeepsTheFadeAndSkipsTheLift() throws {
        let (runtime, _) = try makeRuntime(reduceMotion: true)
        XCTAssertTrue(runtime.handle("dismiss"))
        _ = runtime.flush()
        let content = try XCTUnwrap(find(runtime, "content"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "upgrade")).style.opacity, 0)
        XCTAssertEqual(content.style.scale, 1)
        XCTAssertEqual(content.style.offsetY, 0)
        XCTAssertEqual(content.style.animationCurve?.delay ?? -1, 0.2, accuracy: 0.0001)
    }

    func testTheDocumentAsksTheHostToRemoveTheOverlayWhenTheFadeEnds() throws {
        var scheduled: [(kind: LoomTimerKind, delay: Double, fire: () -> Void)] = []
        LoomActionTimers.scheduleFactory = { kind, delay, fire in
            scheduled.append((kind, delay, fire))
            return {}
        }
        let (runtime, sink) = try makeRuntime()
        XCTAssertTrue(runtime.handle("dismiss"))
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.kind, .after)
        XCTAssertEqual(scheduled.first?.delay ?? 0, 0.55, accuracy: 0.0001)
        XCTAssertEqual(sink.events, [])
        scheduled.first?.fire()
        XCTAssertEqual(sink.events, ["dismissed"])
    }

    func testTheOverlayIsOneProgressElementWithTheTitleAndTheValue() throws {
        let (runtime, _) = try makeRuntime()
        let overlay = try XCTUnwrap(find(runtime, "upgrade"))
        XCTAssertEqual(overlay.style.accessibilityLabel, "Optimizing Database")
        XCTAssertEqual(overlay.style.accessibilityRole, "progressIndicator")
        XCTAssertEqual(overlay.style.accessibilityValue, .string("Telegram needs to optimize its database., Keep Telegram open."))
        runtime.set("percent", .int(42))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "upgrade")).style.accessibilityValue, .string("42%"))
        runtime.set("percent", .int(0))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "upgrade")).style.accessibilityValue, .string("Telegram needs to optimize its database., Keep Telegram open."))
    }
}
