import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class MainUpdateFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Hidden until an update is ready; ready or critical shows the capsule; unavailable hides it again",
        "Capsule is the title width + 40, 60 while installing, a 40 pt circle with the update icon when the sidebar is minimised",
        "A click installs the update, except while installing",
        "Critical updates are red at once; ready updates turn green after a day and red after two",
        "Installing shows the spinner in the foreground colour instead of the title",
    ]

    private struct Flow {
        let runtime: LoomRuntime
        var push: ((Value) -> Void)?
        var ages: ((Value) -> Void)?
        var ageTimerRunning: Bool?
        var installs = 0
    }

    private final class Box { var flow: Flow? }

    private func make() throws -> Box {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/main.update.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let box = Box()
        var push: ((Value) -> Void)?
        var ages: ((Value) -> Void)?
        var ageTimerRunning: Bool?
        libraries.implementSource("mainShell.update") { _, _, update in push = update; return {} }
        libraries.implementSource("time.tick") { args, _, update in
            if args.first?.asInt == 86400000 {
                let running = args.count > 3 ? args[3].isTruthy : true
                ageTimerRunning = running
                box.flow?.ageTimerRunning = running
                ages = running ? update : nil
                box.flow?.ages = ages
            }
            return {}
        }
        libraries.implementAction("mainShell.install") { _, _ in box.flow?.installs += 1 }
        libraries.implementAction("ui.shake") { _, _ in }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        box.flow = Flow(runtime: runtime, push: push, ages: ages, ageTimerRunning: ageTimerRunning)
        return box
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 400, height: 80))
    }

    private func update(_ phase: String, agesUpdate: Bool = true, titleWidth: Double = 120) -> Value {
        var fields: [String: Value] = [
            "phase": .string(phase),
            "agesUpdate": .bool(agesUpdate),
            "accentRGB": ["red": 0.3, "green": 0.5, "blue": 0.9],
            "greenRGB": ["red": 0.3, "green": 0.7, "blue": 0.5],
            "redRGB": ["red": 0.9, "green": 0.9, "blue": 0.9],
        ]
        if phase == "ready" || phase == "critical" {
            fields["titleWidth"] = .double(titleWidth)
        }
        return .record(fields)
    }

    func testVisibilityWidthsAndInstall() throws {
        let box = try make()
        let runtime = box.flow!.runtime
        layout(runtime)
        XCTAssertNil(element("install-update", in: runtime.root), legacyBehaviors[0])
        box.flow?.push?(update("ready"))
        layout(runtime)
        var capsule = try XCTUnwrap(element("install-update", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(capsule.frame.width, 160, legacyBehaviors[1])
        XCTAssertEqual(runtime.value(of: "preferredWidth")?.asDouble, 160)
        XCTAssertNotNil(element("title", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(capsule.style.onTap), on: capsule)
        _ = runtime.flush()
        XCTAssertEqual(box.flow?.installs, 1, legacyBehaviors[2])
        box.flow?.push?(update("installing"))
        layout(runtime)
        capsule = try XCTUnwrap(element("install-update", in: runtime.root))
        XCTAssertEqual(capsule.frame.width, 60, legacyBehaviors[1])
        XCTAssertEqual(runtime.value(of: "preferredWidth")?.asDouble, 60)
        XCTAssertNotNil(element("progress", in: runtime.root), legacyBehaviors[4])
        runtime.perform(action: try XCTUnwrap(capsule.style.onTap), on: capsule)
        _ = runtime.flush()
        XCTAssertEqual(box.flow?.installs, 1, legacyBehaviors[2])
        XCTAssertTrue(runtime.handle("layout", [.bool(true)]))
        box.flow?.push?(update("ready"))
        layout(runtime)
        XCTAssertEqual(try XCTUnwrap(element("install-update", in: runtime.root)).frame.width, 40, legacyBehaviors[1])
        XCTAssertEqual(runtime.value(of: "preferredWidth")?.asDouble, 40)
        XCTAssertNotNil(element("icon", in: runtime.root), legacyBehaviors[1])
        box.flow?.push?(update("unavailable"))
        layout(runtime)
        XCTAssertNil(element("install-update", in: runtime.root), legacyBehaviors[0])
    }

    func testTintEscalation() throws {
        let box = try make()
        let runtime = box.flow!.runtime
        box.flow?.push?(update("ready"))
        layout(runtime)
        XCTAssertEqual(box.flow?.ageTimerRunning, true)
        XCTAssertEqual(runtime.value(of: "critical"), .bool(false), legacyBehaviors[3])
        XCTAssertEqual(runtime.value(of: "refreshCaption"), .bool(false))
        box.flow?.ages?(.int(1))
        layout(runtime)
        XCTAssertEqual(runtime.value(of: "refreshCaption"), .bool(true))
        box.flow?.push?(update("critical"))
        layout(runtime)
        XCTAssertEqual(runtime.value(of: "critical"), .bool(true), legacyBehaviors[3])
        XCTAssertEqual(runtime.value(of: "refreshCaption"), .bool(false))
    }

    func testStoreUpdateDoesNotAgeAndDismissesOnInstall() throws {
        let box = try make()
        let runtime = box.flow!.runtime
        box.flow?.push?(update("ready", agesUpdate: false))
        layout(runtime)
        let capsule = try XCTUnwrap(element("install-update", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(box.flow?.ageTimerRunning, false)
        XCTAssertEqual(runtime.value(of: "age"), .int(0))
        runtime.perform(action: try XCTUnwrap(capsule.style.onTap), on: capsule)
        _ = runtime.flush()
        XCTAssertEqual(box.flow?.installs, 1, legacyBehaviors[2])
        box.flow?.push?(update("unavailable", agesUpdate: false))
        layout(runtime)
        XCTAssertNil(element("install-update", in: runtime.root), legacyBehaviors[0])
    }

    func testCapsuleUsesInteractiveGlassAndOnlySpringsForInstallation() throws {
        let box = try make()
        let runtime = box.flow!.runtime
        func publish(_ phase: String) throws -> Element {
            box.flow?.push?(update(phase))
            layout(runtime)
            return try XCTUnwrap(element("install-update", in: runtime.root))
        }

        let ready = try publish("ready")
        XCTAssertEqual(ready.style.animation, 0)
        guard case let .record(glass) = ready.style.backdrop else {
            return XCTFail("Update capsule must carry the interactive glass")
        }
        XCTAssertEqual(glass["material"], .string("glass"))
        XCTAssertEqual(glass["interactive"], .bool(true))
        XCTAssertFalse(ready.style.clip)
        XCTAssertEqual(ready.style.pressScale, 1)
        XCTAssertEqual(ready.style.cursor, "pointingHand")
        XCTAssertEqual(try publish("critical").style.animation, 0)
        let installing = try publish("installing")
        XCTAssertEqual(installing.style.animation, 0.2)
        XCTAssertEqual(installing.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5))
        XCTAssertEqual(try publish("ready").style.animation, 0.2)

        _ = try publish("installing")
        XCTAssertTrue(runtime.handle("layout", [.bool(true)]))
        layout(runtime)
        let compact = try XCTUnwrap(element("install-update", in: runtime.root))
        XCTAssertEqual(compact.style.animation, 0)
        XCTAssertEqual(compact.frame.width, 40)
    }

    func testOddCapsuleWidthsKeepNativeRoundingAcrossInstallation() throws {
        let box = try make()
        let runtime = box.flow!.runtime
        for (parent, installingLeft) in [(500.0, 170.0), (501.0, 171.0)] {
            XCTAssertTrue(runtime.handle("layout", [.bool(false), .double(parent)]))
            box.flow?.push?(update("ready", titleWidth: 103))
            layout(runtime)
            let ready = try XCTUnwrap(element("install-update", in: runtime.root))
            XCTAssertEqual(ready.frame.minX, 129)
            XCTAssertEqual(ready.frame.width, 143)

            box.flow?.push?(update("installing"))
            layout(runtime)
            let installing = try XCTUnwrap(element("install-update", in: runtime.root))
            XCTAssertEqual(installing.frame.minX, installingLeft)
            XCTAssertEqual(installing.frame.width, 60)
        }
    }
}
