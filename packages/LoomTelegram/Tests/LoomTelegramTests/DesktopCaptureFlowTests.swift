import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DesktopCaptureFlowTests: XCTestCase {
    private final class Calls {
        var selected: [String] = []
        var publish: ((Value) -> Void)?
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.desktopcapture.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("desktopCapture.state") { _, _, update in
            calls.publish = update
            return { calls.publish = nil }
        }
        libraries.implementAction("desktopCapture.select") { args, _ in calls.selected.append(args[0].text) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.meta["ready"], .string("data"))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func tile(_ id: String, _ title: String) -> Value {
        .record(["id": .string(id), "title": .string(title)])
    }

    private func state(cameras: [Value] = [], screens: [Value] = [], windows: [Value] = [], selected: String,
                       cameraAccess: Bool = true, sharingAccess: Bool = true) -> Value {
        .record([
            "ready": .bool(true), "cameras": .list(cameras), "screens": .list(screens), "windows": .list(windows),
            "selected": .string(selected), "cameraAccess": .bool(cameraAccess), "sharingAccess": .bool(sharingAccess),
            "accent": .list([.double(76.0 / 255), .double(140.0 / 255), .int(1), .int(1)]),
            "secondary": .list([.double(142.0 / 255), .double(142.0 / 255), .double(147.0 / 255), .int(1)]),
        ])
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    private func realized(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        for list in runtime.lazyForEaches {
            for row in 0..<list.rowCount { _ = runtime.realize(list, row: row) }
        }
        return elements(runtime.root)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        realized(runtime).first { $0.style.id == id }
    }

    private func ringOpacity(_ id: String, in runtime: LoomRuntime) -> CGFloat? {
        element(id, in: runtime)?.children.last?.style.opacity
    }

    func testTilesShowPreviewsOnlyWhenAvailableAndSelectOnTap() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let publish = try XCTUnwrap(calls.publish)
        let cameras = [tile("camera:cam", "FaceTime HD Camera")]
        let screens = [tile("desktop:screen-1", "Built-in Display")]
        let windows = [tile("desktop:window-7", "Notes")]
        publish(state(cameras: cameras, screens: screens, windows: windows,
                      selected: "desktop:screen-1", sharingAccess: false))
        let media = realized(runtime).filter { $0.kind == .media }.map { $0.style.image }
        XCTAssertEqual(media, ["desktopCapture:camera:cam"])
        XCTAssertTrue(realized(runtime).contains { $0.style.text == "Notes" })

        XCTAssertEqual(ringOpacity("desktop:screen-1", in: runtime), 1)
        XCTAssertEqual(ringOpacity("camera:cam", in: runtime), 0)

        runtime.set("hovered", .string("camera:cam"))
        XCTAssertEqual(ringOpacity("camera:cam", in: runtime), 1)

        let notes = try XCTUnwrap(element("desktop:window-7", in: runtime))
        runtime.perform(action: try XCTUnwrap(notes.style.onTap), on: notes)
        XCTAssertEqual(calls.selected, ["desktop:window-7"])

        publish(state(cameras: cameras, screens: screens, windows: windows,
                      selected: "desktop:window-7", cameraAccess: false))
        XCTAssertEqual(realized(runtime).filter { $0.kind == .media }.map { $0.style.image },
                       ["desktopCapture:desktop:screen-1", "desktopCapture:desktop:window-7"])
        XCTAssertEqual(ringOpacity("desktop:screen-1", in: runtime), 0)
        XCTAssertEqual(ringOpacity("desktop:window-7", in: runtime), 1)
    }

    func testUnavailableCaptionRoundsToTheLegacyWholePointCenter() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(state(windows: [tile("desktop:window-7", "Code")], selected: "desktop:window-7", sharingAccess: false))
        let caption = try XCTUnwrap(realized(runtime).first { $0.style.text == "Code" })
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(runtime.root, in: CGSize(width: 700, height: 90))

        XCTAssertEqual(caption.frame.minX, 50)
    }
}
