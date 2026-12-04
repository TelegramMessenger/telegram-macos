import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ModelViewerFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The title is the file name (or 3D Model) and the status reads Loading until the scene reports; a failed load shows the display-failed text.",
        "Reset, wireframe, auto-rotate, lighting and background do nothing until the model has loaded.",
        "Wireframe and auto-rotate toggle and show as active; lighting cycles studio, soft, dramatic; the background cycles automatic, light, dark; reset recentres the camera.",
        "Info toggles the info card, which lists the file name, file details and loaded statistics.",
        "Open, Show in Finder and Save As appear only when the chat allows them and run the library actions."
    ]

    private final class Calls {
        var actions: [String] = []
        var infoArgs: [Value] = []
    }

    private func runtime(canOpen: Bool = true, canFinder: Bool = true, canSave: Bool = true, fileExtension: String? = "obj") throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ModelPreviewUI/Sources/ModelPreviewUI/Loom/model.viewer.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let catalog = try Data(contentsOf: packages.deletingLastPathComponent().appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: catalog, format: nil) as? [String: String])
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("modelViewer.info") { args in
            calls.infoArgs.append(args[0])
            var fields: [String: Value] = ["size": "1 KB"]
            fields["format"] = fileExtension.map(Value.string)
            if case .record = args[0] { fields["dimensions"] = ["2", "3.125", "4"] }
            return .record(fields)
        }
        for name in ["modelViewer.open", "modelViewer.showInFinder", "modelViewer.saveAs"] {
            libraries.implementAction(name) { _, _ in calls.actions.append(name) }
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: [
            "title": "cube.obj", "canOpen": .bool(canOpen), "canFinder": .bool(canFinder), "canSave": .bool(canSave)
        ], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var labels: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { labels.append($0.style.text) } }
        return labels
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(element(runtime, "tool." + id), id)
        let action = try XCTUnwrap(element.style.onTap, id)
        runtime.perform(action: action, on: element)
        _ = runtime.flush()
    }

    private func scene(_ runtime: LoomRuntime) -> String {
        element(runtime, "scene")?.style.image ?? ""
    }

    private func load(_ runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle("sceneChanged", [["status": "loaded", "stats": ["vertices": 8, "triangles": 12, "meshes": 1, "x": 2, "y": 3.125, "z": 4]]]))
        _ = runtime.flush()
    }

    func testLoadingThenLoadedAndFailed() throws {
        let (runtime, calls) = try runtime()
        XCTAssertEqual(runtime.value(of: "title"), "cube.obj", legacyBehaviors[0])
        let fileDetails = ["cube.obj", "Size: ", "1 KB", "Format: ", "OBJ"]
        XCTAssertEqual(texts(runtime), ["Loading…"] + fileDetails)
        XCTAssertEqual(calls.infoArgs.last, .null)
        load(runtime)
        XCTAssertNil(element(runtime, "status"))
        XCTAssertEqual(texts(runtime), fileDetails + ["Vertices: ", "8", "Triangles: ", "12", "Meshes: ", "1", "Dimensions: ", "2 × 3.125 × 4"])
        guard case .record? = calls.infoArgs.last else { return XCTFail("info not refreshed with the statistics") }

        let (failed, _) = try self.runtime(fileExtension: nil)
        XCTAssertTrue(failed.handle("sceneChanged", [["status": "failed", "stats": .null]]))
        _ = failed.flush()
        XCTAssertEqual(texts(failed), ["This 3D model can't be displayed.", "cube.obj", "Size: ", "1 KB"])
        try tap(failed, "wireframe")
        XCTAssertEqual(failed.value(of: "wireframe"), false, legacyBehaviors[1])
    }

    func testMeshCountsUseLocalDecimalGrouping() throws {
        let (runtime, _) = try runtime()
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let vertices = try XCTUnwrap(formatter.string(from: 1234567))
        let triangles = try XCTUnwrap(formatter.string(from: 9876))
        XCTAssertTrue(runtime.handle("sceneChanged", [["status": "loaded", "stats": ["vertices": 1234567, "triangles": 9876, "meshes": 0, "x": 2, "y": 3.125, "z": 4]]]))
        _ = runtime.flush()
        XCTAssertEqual(Array(texts(runtime).suffix(8)), ["Vertices: ", vertices, "Triangles: ", triangles, "Meshes: ", "0", "Dimensions: ", "2 × 3.125 × 4"])
    }

    func testSceneToolsWaitForTheModel() throws {
        let (runtime, _) = try runtime()
        for id in ["reset", "wireframe", "rotate", "lighting", "background"] {
            XCTAssertTrue(try XCTUnwrap(element(runtime, "tool." + id)).style.disabled, legacyBehaviors[1])
            try tap(runtime, id)
        }
        XCTAssertEqual(scene(runtime), "modelViewer:0:0:studio:automatic:0", legacyBehaviors[1])
        XCTAssertFalse(try XCTUnwrap(element(runtime, "tool.info")).style.disabled)
    }

    func testToolsToggleAndCycle() throws {
        let (runtime, _) = try runtime()
        load(runtime)
        try tap(runtime, "wireframe")
        try tap(runtime, "rotate")
        XCTAssertEqual(scene(runtime), "modelViewer:1:1:studio:automatic:0", legacyBehaviors[2])
        var lightings: [String] = []
        for _ in 0..<3 {
            try tap(runtime, "lighting")
            lightings.append(runtime.value(of: "lighting")?.asString ?? "")
        }
        XCTAssertEqual(lightings, ["soft", "dramatic", "studio"], legacyBehaviors[2])
        var backdrops: [String] = []
        for _ in 0..<3 {
            try tap(runtime, "background")
            backdrops.append(runtime.value(of: "backdrop")?.asString ?? "")
        }
        XCTAssertEqual(backdrops, ["light", "dark", "automatic"], legacyBehaviors[2])
        try tap(runtime, "reset")
        try tap(runtime, "wireframe")
        XCTAssertEqual(scene(runtime), "modelViewer:0:1:studio:automatic:1", legacyBehaviors[2])
        try tap(runtime, "lighting")
        XCTAssertEqual(element(runtime, "tool.lighting")?.style.accessibilityLabel, "Lighting: Soft")
    }

    func testInfoToggle() throws {
        let (runtime, _) = try runtime()
        XCTAssertNotNil(element(runtime, "info"), legacyBehaviors[3])
        try tap(runtime, "info")
        XCTAssertNil(element(runtime, "info"), legacyBehaviors[3])
        try tap(runtime, "info")
        XCTAssertNotNil(element(runtime, "info"))
    }

    func testFileActionsFollowPermissions() throws {
        let (runtime, calls) = try runtime()
        try tap(runtime, "open")
        try tap(runtime, "finder")
        try tap(runtime, "save")
        XCTAssertEqual(calls.actions, ["modelViewer.open", "modelViewer.showInFinder", "modelViewer.saveAs"], legacyBehaviors[4])

        let (restricted, _) = try self.runtime(canOpen: false, canFinder: false, canSave: false)
        for id in ["open", "finder", "save"] {
            XCTAssertNil(element(restricted, "tool." + id), legacyBehaviors[4])
        }
    }
}
