import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CallSettingsFlowTests: XCTestCase {
    private func device(_ id: String, _ title: String, connected: Bool = true, suspended: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(title), "isConnected": .bool(connected), "isSuspended": .bool(suspended)])
    }

    private func devices(camera: String? = nil, input: String? = nil, output: String? = nil, cameras: [Value]? = nil, inputs: [Value]? = nil, defaultInput: String? = "mic1") -> Value {
        .record([
            "camera": .list(cameras ?? [device("cam1", "FaceTime HD"), device("cam2", "Desk View", suspended: true)]),
            "input": .list(inputs ?? [device("mic1", "MacBook Microphone"), device("mic2", "AirPods")]),
            "output": [["id": "out1", "title": "MacBook Speakers"], ["id": "out2", "title": "AirPods"]],
            "defaultCamera": .string("cam1"),
            "defaultInput": defaultInput.map(Value.string) ?? .null,
            "selected": .record(["camera": camera.map(Value.string) ?? .null, "input": input.map(Value.string) ?? .null, "output": output.map(Value.string) ?? .null]),
        ])
    }

    private func record(_ v: Value) -> [String: Value] {
        if case let .record(r) = v { return r.dictionary }
        return [:]
    }

    func testCallSettingsResolvesDevicesAndPicksThroughMenus() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.settings.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var level: ((Value) -> Void)?
        var captions: ((Value) -> Void)?
        var meterDevices: [String] = []
        var calls: [String] = []
        var menus: [(String, Value)] = []
        libraries.implementSource("calls.devices") { _, _, update in
            push = update
            return { push = nil }
        }
        libraries.implementSource("calls.inputLevel") { args, _, update in
            let deviceUID = args.first?.asString ?? ""
            meterDevices.append(deviceUID)
            update(.int(0))
            guard !deviceUID.isEmpty else { return {} }
            level = update
            return { level = nil }
        }
        libraries.implementSource("calls.captionState") { _, _, update in
            captions = update
            return { captions = nil }
        }
        var captionChanges: [Value] = []
        libraries.implementAction("calls.setCaptions") { args, _ in captionChanges.append(args[0]) }
        libraries.implementAction("calls.requestAccess") { _, _ in calls.append("access") }
        libraries.implementAction("calls.setDevice") { args, _ in calls.append("set \(args[0].text) \(args[1].text)") }
        libraries.implementAction("ui.menu") { args, call in
            menus.append((args[0].text, args[1]))
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.calls"))
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(calls, ["access"])

        func all(_ match: (Element) -> Bool) -> [Element] {
            _ = runtime.flush()
            var out: [Element] = []
            func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
            visit(runtime.root)
            return out
        }
        func row(_ id: String) -> Element? { all { $0.style.id == id }.first }
        func texts(_ id: String) -> [String] {
            guard let row = row(id) else { return [] }
            var out: [String] = []
            func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
            visit(row)
            return out
        }
        func media() -> [String] { all { $0.kind == .media }.map { $0.style.image } }
        func activeBars() -> Int { all { $0.kind == .image && $0.style.image == "icon.callLevelOn" }.count }

        XCTAssertNil(row("camera"), "nothing renders before the first devices value, as legacy shows an empty list")
        XCTAssertEqual(meterDevices, [""])
        push?(devices())
        XCTAssertEqual(texts("camera"), ["CallSettings.Input.Text", "CallSettings.Device.Default"])
        XCTAssertEqual(media(), ["camera:cam1"], "Default previews the system default camera")
        XCTAssertEqual(all { $0.kind == .image && $0.style.image.hasPrefix("icon.callLevel") }.count, 20, "the level meter has 20 bars")
        XCTAssertEqual(meterDevices, ["", "mic1"])
        XCTAssertEqual(texts("output").last, "CallSettings.Device.Default")
        XCTAssertNil(row("captions"))
        captions?(["available": true, "enabled": false])
        XCTAssertEqual(texts("captions"), ["GroupCall.TitleView.LiveCaptions"])
        let captionsRow = try XCTUnwrap(row("captions"))
        runtime.perform(action: try XCTUnwrap(captionsRow.style.onMenu), on: captionsRow)
        XCTAssertTrue(menus.isEmpty)
        runtime.perform(action: try XCTUnwrap(captionsRow.style.onTap), on: captionsRow)
        XCTAssertEqual(captionChanges, [.bool(true)])
        captions?(["available": true, "enabled": true])
        let enabledCaptions = try XCTUnwrap(row("captions"))
        runtime.perform(action: try XCTUnwrap(enabledCaptions.style.onTap), on: enabledCaptions)
        XCTAssertEqual(captionChanges, [.bool(true), .bool(false)])
        captions?(["available": false, "enabled": true])
        XCTAssertNil(row("captions"))
        XCTAssertTrue(runtime.handle("toggle", [.string("captions")]))
        XCTAssertEqual(captionChanges, [.bool(true), .bool(false)])


        level?(.int(18))
        XCTAssertEqual(activeBars(), 10)
        level?(.int(36))
        XCTAssertEqual(activeBars(), 20)

        push?(devices(camera: "cam2", input: "mic2", output: "out2"))
        XCTAssertEqual(texts("camera").last, "Desk View")
        XCTAssertEqual(media(), [], "a selected camera that is suspended shows no preview")
        XCTAssertEqual(texts("input").last, "AirPods")
        XCTAssertEqual(texts("output").last, "AirPods")
        XCTAssertEqual(meterDevices.last, "mic2")
        XCTAssertEqual(activeBars(), 0)

        push?(devices(camera: "gone"))
        XCTAssertEqual(texts("camera").last, "FaceTime HD", "a missing camera falls back to the first available one")
        XCTAssertEqual(media(), ["camera:cam1"])

        push?(devices(camera: "gone", cameras: []))
        XCTAssertEqual(texts("camera").last, "CallSettings.Device.Default")
        XCTAssertEqual(media(), [])

        push?(devices(input: "mic1", inputs: [device("mic1", "Built-in Mic", connected: false)]))
        XCTAssertEqual(texts("input").last, "Built-in Mic")
        XCTAssertEqual(all { $0.kind == .image && $0.style.image.hasPrefix("icon.callLevel") }.count, 0)
        XCTAssertEqual(meterDevices.last, "")
        XCTAssertNil(level)
        push?(devices(input: "gone", inputs: [device("mic1", "Built-in Mic", connected: false), device("mic2", "AirPods")]))
        XCTAssertEqual(texts("input").last, "AirPods")
        XCTAssertEqual(meterDevices.last, "mic2")
        XCTAssertNotNil(level)
        push?(devices(inputs: [], defaultInput: nil))
        XCTAssertEqual(texts("input").last, "CallSettings.Device.Default")
        XCTAssertEqual(meterDevices.last, "")
        XCTAssertNil(level)

        push?(devices())
        let camera = try XCTUnwrap(row("camera"))
        runtime.perform(action: try XCTUnwrap(camera.style.onTap), on: camera)
        let menu = try XCTUnwrap(menus.last)
        XCTAssertEqual(menu.0, "cameraPicked")
        guard case let .list(items) = menu.1 else { return XCTFail("menu items") }
        XCTAssertEqual(items.map { record($0)["title"]?.text ?? "" }, ["CallSettings.Device.Default", "FaceTime HD", "Desk View"])
        XCTAssertEqual(items.map { record($0)["id"]?.text ?? "-" }, ["", "cam1", "cam2"])
        XCTAssertEqual(items.map { record($0)["available"] }, [nil, .bool(true), .bool(false)])
        XCTAssertTrue(runtime.handle("cameraPicked", [.string("cam2")]))
        XCTAssertTrue(runtime.handle("cameraPicked", [.string("")]))

        let output = try XCTUnwrap(row("output"))
        runtime.perform(action: try XCTUnwrap(output.style.onMenu), on: output)
        XCTAssertEqual(menus.last?.0, "outputPicked")
        XCTAssertTrue(runtime.handle("outputPicked", [.string("out1")]))
        XCTAssertTrue(runtime.handle("inputPicked", [.string("mic2")]))
        XCTAssertEqual(calls, ["access", "set camera cam2", "set camera ", "set output out1", "set input mic2"])
        XCTAssertTrue(runtime.handle("willDisappear"))
        _ = runtime.flush()
        XCTAssertNil(level)
        XCTAssertEqual(meterDevices.last, "")
        XCTAssertTrue(runtime.handle("willAppear"))
        _ = runtime.flush()
        XCTAssertNotNil(level)
        XCTAssertEqual(meterDevices.last, "mic1")
    }
}
