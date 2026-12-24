import AppKit
import LoomAssetWire
import XCTest
import BoundedMemory
import PlatformServices
import WidgetSandbox
import WidgetSandboxNova
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetRenderXPCTests: XCTestCase {
    func testCheckedRendererReplyCarriesTypedGeometry() {
        let state = WidgetRenderState(hasSelection: true, selectedText: "Hello",
                                      horizontalScrollRegions: [CGRect(x: 10, y: 12, width: 100, height: 22)])
        let payload = WidgetRenderReplyEncoder.encode(state)
        XCTAssertEqual(WidgetRenderXPCInterface.decodeReply(WidgetRenderState.self, from: payload), state)
        XCTAssertNil(WidgetRenderXPCInterface.decodeReply(WidgetRenderState.self, from: payload.dropLast()))
        let legacy = WidgetRenderXPCInterface.encode(state)
        XCTAssertNil(WidgetRenderXPCInterface.decodeReply(WidgetRenderState.self, from: legacy))
    }

    func testPreparedMessageSourceSizeCoversItsPayload() throws {
        let source = Data(#"{"type":"event","ev":{"type":"input","value":"abc"}}"#.utf8)
        let payload = try XCTUnwrap(WidgetRenderReplyEncoder.prepareJSON(source))
        let value = try LoomAssetValuePayload.decode(payload, limits: .widgetRenderMessage)
        var nodes = 0
        XCTAssertEqual(Receiver.minimumSourceBytes(value, nodes: &nodes), source.count)
        XCTAssertEqual(nodes, 5)
        let list = Data(#"[1,"",[],{},null,false]"#.utf8)
        var listNodes = 0
        let listValue = try LoomAssetValuePayload.decode(try XCTUnwrap(WidgetRenderReplyEncoder.prepareJSON(list)), limits: .widgetRenderMessage)
        XCTAssertEqual(Receiver.minimumSourceBytes(listValue, nodes: &listNodes), list.count)
        XCTAssertEqual(listNodes, 7)
    }

    private var rig: WidgetHelperRig!
    private var service: WidgetRenderService!
    private var window: NSWindow!

    private let counter = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; font: 16px system-ui, sans-serif; }
    #count { display: block; width: 200px; height: 60px; font-size: 24px; background: #3a7bfd; color: #fff; border: 0; border-radius: 12px; }
    </style></head><body>
    <button id="count">Count 0</button>
    <p id="note">Drawn by the widget render service</p>
    <script>
    var n = 0;
    document.getElementById('count').addEventListener('click', function () {
      n += 1;
      document.getElementById('count').textContent = 'Count ' + n;
    });
    </script>
    </body></html>
    """

    private let fading = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; }
    #hide { display: block; width: 200px; height: 40px; }
    #box { width: 200px; height: 120px; background: #ff0000; }
    #spin { width: 10px; height: 10px; background: #0000ff; animation: spin 1s linear infinite; }
    @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
    </style></head><body>
    <button id="hide">Hide</button>
    <div id="box"></div>
    <div id="spin"></div>
    <script>
    document.getElementById('hide').addEventListener('click', function () {
      document.getElementById('box').style.background = 'transparent';
    });
    </script>
    </body></html>
    """

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUpWithError() throws {
        service = WidgetRenderService()
        service.requiresSandbox = false
        rig = WidgetHelperRig(service)
        RemoteWidgetRenderer.channels = rig.channels
        window = makeTestWindow()
    }

    override func tearDownWithError() throws {
        window.orderOut(nil)
        window.close()
        RemoteWidgetRenderer.channels = nil
        rig = nil
    }

    private func spin(until condition: () -> Bool, timeout: TimeInterval = 20) -> Bool {
        spinMain(until: condition, timeout: timeout)
    }

    private func opaquePixels(_ image: NSImage?) -> Int {
        opaquePixelCount(image)
    }

    private func makeHost(_ html: String) throws -> (WidgetHost, RemoteWidgetRenderer) {
        try makeRemoteHost(html, in: window)
    }

    private func agentState(_ renderer: RemoteWidgetRenderer) -> [String: Any]? {
        var state: [String: Any]?
        var done = false
        renderer.agentState { value in
            state = value
            done = true
        }
        _ = spin(until: { done }, timeout: 10)
        return state
    }

    private func element(_ state: [String: Any]?, id: String) -> CGRect? {
        let elements = state?["elements"] as? [[String: Any]] ?? []
        guard let rect = elements.first(where: { $0["elementId"] as? String == id })?["rect"] as? [Int], rect.count == 4 else {
            return nil
        }
        return CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
    }

    private let redBox = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; }
    #box { width: 300px; height: 200px; background: #ff0000; }
    </style></head><body><div id="box"></div></body></html>
    """

    private func colorCounts(_ image: NSImage?) -> (red: Int, gray: Int) {
        guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return (0, 0)
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        var red = 0
        var gray = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else {
                    continue
                }
                if color.redComponent > 0.8 && color.greenComponent < 0.25 {
                    red += 1
                } else if abs(color.redComponent - color.greenComponent) < 0.04 && abs(color.greenComponent - color.blueComponent) < 0.04 && color.redComponent > 0.15 && color.redComponent < 0.5 {
                    gray += 1
                }
            }
        }
        return (red, gray)
    }

    func testTheContentFilterMatrixGraysFramesInTheServiceAndRedrawsWhenItChanges() throws {
        let monochrome = (0 ..< 3).flatMap { _ in [0.299, 0.587, 0.114] }
        let (host, renderer) = try makeHost(redBox)
        renderer.colorMatrix = monochrome
        XCTAssertTrue(spin(until: { self.colorCounts(renderer.snapshot()).gray > 100 }), "frames were not grayed: \(self.colorCounts(renderer.snapshot()))")
        XCTAssertEqual(colorCounts(renderer.snapshot()).red, 0)
        renderer.colorMatrix = nil
        XCTAssertTrue(spin(until: { self.colorCounts(renderer.snapshot()).red > 100 }), "no colored frame after the filter was removed: \(self.colorCounts(renderer.snapshot()))")
        host.destroy()
    }

    func testAWidgetRunsInTheServiceAndItsFramesComeBack() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && host.diagnostics.height > 0 && self.opaquePixels(renderer.snapshot()) > 100 }), "no frame from the service; frames \(renderer.framesShown), height \(host.diagnostics.height), death \(renderer.deathReason ?? "none")")
        let state = agentState(renderer)
        XCTAssertTrue((state?["text"] as? String)?.contains("Count 0") == true, "\(String(describing: state))")
        XCTAssertNotNil(element(state, id: "count"))
        host.destroy()
    }

    func testAClickOnTheShownFrameReachesTheWidget() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.element(self.agentState(renderer), id: "count") != nil }))
        let rect = try XCTUnwrap(element(agentState(renderer), id: "count"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let picture = renderer.snapshot()
        let before = picture?.tiffRepresentation
        XCTAssertNotNil(before)
        let view = renderer.view
        let location = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown {
                view.mouseDown(with: event)
            } else {
                view.mouseUp(with: event)
            }
        }
        XCTAssertTrue(spin(until: { (self.agentState(renderer)?["text"] as? String)?.contains("Count 1") == true }, timeout: 10), "the click didn't reach the widget: \(String(describing: agentState(renderer)?["text"]))")
        XCTAssertTrue(spin(until: { renderer.snapshot()?.tiffRepresentation != before }, timeout: 5), "the change was not drawn into a new frame")
        XCTAssertEqual(picture?.tiffRepresentation, before, "a snapshot keeps its own pixels")
        host.destroy()
    }

    func testHoverEventsWithoutClicksAreForwarded() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        let view = renderer.view
        let location = view.convert(NSPoint(x: 20, y: 20), to: nil)
        let time = ProcessInfo.processInfo.systemUptime
        let entered = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        let exited = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseExited, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        let moved = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseEntered(with: entered)
        view.mouseMoved(with: moved)
        view.mouseExited(with: exited)
        XCTAssertTrue(spin(until: { self.agentState(renderer) != nil }, timeout: 5), "the service stopped answering after hover events")
        host.destroy()
    }

    private func pixel(_ image: NSImage?, x: Int, y: Int) -> (red: UInt8, alpha: UInt8)? {
        guard let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil), let data = cgImage.dataProvider?.data, x < cgImage.width, y < cgImage.height else {
            return nil
        }
        let bytes = [UInt8](data as Data)
        let offset = y * cgImage.bytesPerRow + x * 4
        return (bytes[offset + 2], bytes[offset + 3])
    }

    func testANewFrameDoesNotKeepWhatAnOlderFrameDrewThere() throws {
        let (host, renderer) = try makeHost(fading)
        XCTAssertTrue(spin(until: { renderer.framesShown > 6 && (self.pixel(renderer.snapshot(), x: 200, y: 200)?.alpha ?? 0) == 255 }), "the red box never showed: frames \(renderer.framesShown)")
        XCTAssertEqual(pixel(renderer.snapshot(), x: 200, y: 200)?.red, 255)
        XCTAssertEqual(pixel(renderer.snapshot(), x: 390, y: 310)?.red, 255, "the right and bottom of the box are drawn at the screen's scale")
        let elements = agentState(renderer)?["elements"] as? [[String: Any]] ?? []
        let id = try XCTUnwrap(elements.first { $0["elementId"] as? String == "hide" }?["id"] as? Int)
        var done = false
        renderer.agentClick(element: id, point: nil) { _ in done = true }
        XCTAssertTrue(spin(until: { done }))
        let shown = renderer.framesShown
        XCTAssertTrue(spin(until: { renderer.framesShown > shown + 6 }), "frames stopped after the click")
        XCTAssertEqual(pixel(renderer.snapshot(), x: 200, y: 200)?.alpha, 0, "the box's old pixels stayed in the frame")
        host.destroy()
    }

    func testAnimatedHeightChangesReuseTheFrameSurfaces() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        let resets = renderer.surfaceResets
        for step in 1 ... 12 {
            host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300 + CGFloat(step) * 4)
            RunLoop.main.run(until: Date().addingTimeInterval(0.016))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(renderer.surfaceResets, resets, "a height change inside the canvas made new surfaces")
        let shown = renderer.framesShown
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 700)
        XCTAssertTrue(spin(until: { renderer.surfaceResets == resets + 1 }, timeout: 5))
        XCTAssertTrue(spin(until: { renderer.framesShown > shown }, timeout: 5), "no frame after the canvas grew")
        host.destroy()
    }

    func testAStillWidgetKeepsTwoSurfacesAndAHiddenOneGivesThemBack() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertLessThanOrEqual(renderer.heldSurfaces, WidgetRenderXPCInterface.initialSlots, "a widget that doesn't move needs no more than two surfaces")
        XCTAssertTrue(spin(until: { renderer.heldSurfaces == 1 }, timeout: 4), "a still widget kept a surface it doesn't show")
        XCTAssertNotNil(renderer.snapshot())
        let elements = agentState(renderer)?["elements"] as? [[String: Any]] ?? []
        let id = try XCTUnwrap(elements.first { $0["elementId"] as? String == "count" }?["id"] as? Int)
        let before = renderer.snapshot()?.tiffRepresentation
        var clicked = false
        renderer.agentClick(element: id, point: nil) { _ in clicked = true }
        let start = CACurrentMediaTime()
        XCTAssertTrue(spin(until: { clicked && renderer.snapshot()?.tiffRepresentation != before }, timeout: 3), "the widget didn't draw again after its idle trim")
        XCTAssertLessThan(CACurrentMediaTime() - start, 0.5)
        XCTAssertEqual(renderer.heldSurfaces, 2)
        let resets = renderer.surfaceResets
        renderer.setVisible(false)
        XCTAssertTrue(spin(until: { renderer.surfaceResets > resets }, timeout: 3), "a hidden widget kept its surfaces")
        XCTAssertEqual(renderer.heldSurfaces, 0)
        XCTAssertNotNil(renderer.snapshot(), "the frame on screen stays after the surfaces go back")
        let shown = renderer.framesShown
        renderer.setVisible(true)
        XCTAssertTrue(spin(until: { renderer.framesShown > shown }, timeout: 5), "no frame after the widget came back")
        host.destroy()
    }

    func testAnAnimationIsDeliveredAtTheDisplayRate() throws {
        let (host, renderer) = try makeHost(fading)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let start = renderer.framesShown
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let rate = renderer.framesShown - start
        XCTAssertGreaterThanOrEqual(rate, 30, "a running animation reached the app at \(rate) frames a second")
        XCTAssertLessThanOrEqual(rate, 250, "frames are not paced to the display: \(rate) a second")
        host.destroy()
    }

    private let selectableText = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; font: 20px system-ui, sans-serif; user-select: text; }
    </style></head><body>
    <p id="line">alpha beta gamma delta epsilon zeta</p>
    </body></html>
    """

    func testCopyTakesTheLatestSelection() throws {
        let (host, renderer) = try makeHost(selectableText)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.element(self.agentState(renderer), id: "line") != nil }))
        let rect = try XCTUnwrap(element(agentState(renderer), id: "line"))
        let view = renderer.view
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let location = view.convert(NSPoint(x: x, y: rect.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        try send(.leftMouseDown, rect.minX + 2)
        try send(.leftMouseDragged, rect.minX + 40)
        try send(.leftMouseUp, rect.minX + 40)
        XCTAssertTrue(spin(until: { renderer.selectedText?.isEmpty == false }, timeout: 5), "the short drag selected nothing")
        XCTAssertEqual(renderer.selectedText?.contains("epsilon"), false)
        try send(.leftMouseDown, rect.minX + 2)
        try send(.leftMouseDragged, rect.minX + 80)
        try send(.leftMouseDragged, rect.maxX - 2)
        try send(.leftMouseUp, rect.maxX - 2)
        XCTAssertTrue(spin(until: { renderer.selectedText?.contains("epsilon") == true }, timeout: 5), "Copy would take the first selection: \(renderer.selectedText ?? "nil")")
        host.destroy()
    }

    private let picker = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; font: 16px system-ui, sans-serif; }
    #ctx { display: block; width: 200px; height: 40px; background: #3a7bfd; touch-action: none; }
    </style></head><body>
    <p id="out">none</p>
    <div id="ctx">menu</div>
    <script>
    document.getElementById('ctx').addEventListener('contextmenu', function (e) {
      e.preventDefault();
      document.getElementById('out').textContent = 'context';
    });
    </script>
    </body></html>
    """

    func testAMenuChoiceTheAppNeverOfferedIsDropped() {
        let menu = WidgetRemoteMenu(items: [WidgetRemoteMenu.Item(kind: .header, title: "H", enabled: false, selected: false), WidgetRemoteMenu.Item(kind: .option, title: "A", enabled: false, selected: false), WidgetRemoteMenu.Item(kind: .option, title: "B", enabled: true, selected: false)], x: -50, top: 1e9, width: 1e9, height: .infinity)
        XCTAssertNil(menu.bounded(within: CGSize(width: 100, height: 100)))
        let bounded = WidgetRemoteMenu(items: menu.items, x: -50, top: 1e9, width: 1e9, height: 10).bounded(within: CGSize(width: 100, height: 100))
        XCTAssertEqual(bounded?.x, 0)
        XCTAssertEqual(bounded?.top, 100)
        XCTAssertEqual(bounded?.width, 100)
        XCTAssertEqual(bounded?.height, 0)
        XCTAssertFalse(menu.accepts(0))
        XCTAssertFalse(menu.accepts(1))
        XCTAssertTrue(menu.accepts(2))
        XCTAssertFalse(menu.accepts(3))
        XCTAssertFalse(menu.accepts(-1))
        XCTAssertNil(WidgetRemoteMenu(items: Array(repeating: menu.items[2], count: WidgetRemoteMenu.maxItems + 1), x: 0, top: 0, width: 1, height: 1).bounded(within: CGSize(width: 100, height: 100)))
    }

    func testARightClickTheWidgetClaimsGoesToTheWidget() throws {
        let (host, renderer) = try makeHost(picker)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.element(self.agentState(renderer), id: "ctx") != nil }))
        let rect = try XCTUnwrap(element(agentState(renderer), id: "ctx"))
        var claimed: Bool?
        renderer.ask(WidgetRemoteAsk(call: .menuClick, x: Double(rect.midX), y: Double(rect.midY))) { claimed = $0.ok }
        XCTAssertTrue(spin(until: { claimed != nil }, timeout: 10))
        XCTAssertTrue(spin(until: { (self.agentState(renderer)?["text"] as? String)?.contains("context") == true }, timeout: 10), "the widget's contextmenu listener never ran: \(String(describing: self.agentState(renderer)?["text"]))")
        var plain: Bool?
        let out = try XCTUnwrap(element(agentState(renderer), id: "out"))
        renderer.ask(WidgetRemoteAsk(call: .menuClick, x: Double(out.midX), y: Double(out.midY))) { plain = $0.ok }
        XCTAssertTrue(spin(until: { plain != nil }, timeout: 10))
        XCTAssertEqual(plain, false, "a right click on plain text must fall through to the chat menu")
        XCTAssertEqual(claimed, true, "the widget's contextmenu listener did not claim the right click")
        host.destroy()
    }

    private var stageWindows: Int {
        return NSApplication.shared.windows.filter { $0.isVisible && $0.frame.origin == WidgetRenderStage.origin }.count
    }

    func testAClosedWidgetLeavesNoSessionOrWindowBehind() throws {
        for _ in 0 ..< 3 {
            let (host, renderer) = try makeHost(counter)
            XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
            XCTAssertGreaterThan(stageWindows, 0)
            host.destroy()
            host.view.removeFromSuperview()
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        }
        XCTAssertTrue(spin(until: { WidgetRenderSession.alive == 0 && self.stageWindows == 0 }, timeout: 5), "\(WidgetRenderSession.alive) render sessions and \(stageWindows) stage windows outlived their widgets")
    }

    func testTheServiceCannotFakeAClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        let click = "{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"click\",\"targetId\":1}}"
        let escaped = "{\"type\":\"event\",\"tr\\u0075sted\":true,\"ev\":{\"type\":\"click\",\"targetId\":1}}"
        let gesture = "{\"type\": \"gesture\", \"x\": 1, \"y\": 1}"
        let plain = "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"load\"}}"
        XCTAssertFalse(renderer.trusts(click), "a click with no input behind it")
        XCTAssertFalse(renderer.trusts(escaped), "a click whose key is spelled with an escape")
        XCTAssertFalse(renderer.trusts(gesture), "a gesture claim with no press behind it")
        XCTAssertTrue(renderer.trusts(plain))
        XCTAssertTrue(renderer.trusts("{\"type\":\"size\",\"height\":100}"))
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        XCTAssertTrue(renderer.trusts(gesture))
        XCTAssertTrue(renderer.trusts(click), "a real press lets the widget's click through")
        renderer.destroy()
    }

    private static func trusted(_ json: String?) -> Bool {
        guard let json = json, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return false
        }
        return object["trusted"] as? Bool == true
    }

    private static func event(_ type: String, trusted: Bool = true) -> String {
        return "{\"type\":\"event\",\"trusted\":\(trusted),\"ev\":{\"type\":\"\(type)\",\"targetId\":1,\"detail\":1}}"
    }

    func testHoverAndScrollAloneGrantNoTrustedInput() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let move = Self.event("pointermove")
        let gesture = "{\"type\":\"gesture\",\"x\":1,\"y\":1}"
        renderer.input(WidgetRemoteInput(kind: .move, x: 1, y: 1))
        renderer.input(WidgetRemoteInput(kind: .scroll, x: 1, y: 1))
        renderer.input(WidgetRemoteInput(kind: .exit, x: 1, y: 1))
        XCTAssertFalse(Self.trusted(renderer.admitted(Self.event("click"))), "hover and scroll let a forged click through")
        XCTAssertNil(renderer.admitted(Self.event("pointerdown")), "hover and scroll let a forged press through")
        XCTAssertNil(renderer.admitted(gesture), "hover and scroll let a gesture claim through")
        let delivered = try XCTUnwrap(renderer.admitted(move), "a hover event is still delivered")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(delivered.utf8)) as? [String: Any])
        XCTAssertEqual(object["trusted"] as? Bool, false, "it arrives as an untrusted event")
        XCTAssertNil(renderer.admitted(Self.event("contextmenu")), "a contextmenu with no right click behind it")
    }

    func testOneRealPressBuysOneActivation() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let gesture = "{\"type\":\"gesture\",\"x\":1,\"y\":1}"
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        XCTAssertNotNil(renderer.admitted(gesture))
        XCTAssertNil(renderer.admitted(gesture), "a second gesture claim from one press")
        for type in ["pointerdown", "mousedown", "pointerup", "mouseup", "click"] {
            XCTAssertNotNil(renderer.admitted(Self.event(type)), type)
        }
        for type in ["pointerdown", "click", "mousedown", "pointerup"] {
            XCTAssertFalse(Self.trusted(renderer.admitted(Self.event(type))), "a replayed \(type) after the press's own")
        }
        XCTAssertNil(renderer.admitted(Self.event("pointerdown")), "a replayed pointerdown would restart the host's chain")
        XCTAssertNil(renderer.admitted(Self.event("pointerdown", trusted: false)), "an untrusted pointerdown would restart the host's chain")
        XCTAssertNotNil(renderer.admitted(Self.event("pointermove")), "a drag move during the press")
        renderer.input(WidgetRemoteInput(kind: .up, x: 1, y: 1))
        XCTAssertNil(renderer.admitted(Self.event("pointerdown")), "a release is not a new press")
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        XCTAssertNotNil(renderer.admitted(Self.event("pointerdown")), "the next real press buys the next activation")
        XCTAssertNil(renderer.admitted(gesture), "a claim after the press's first activation")
    }

    func testARightClickQueryGrantsOnlyOneContextMenu() throws {
        let (host, renderer) = try makeHost(counter)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        var answered = false
        renderer.ask(WidgetRemoteAsk(call: .menuClick, x: 1, y: 1)) { _ in answered = true }
        XCTAssertNil(renderer.admitted(Self.event("pointerdown")), "a right click query opened the press window")
        XCTAssertFalse(Self.trusted(renderer.admitted(Self.event("click"))))
        XCTAssertNotNil(renderer.admitted(Self.event("contextmenu")))
        XCTAssertNil(renderer.admitted(Self.event("contextmenu")), "one right click, one contextmenu")
        renderer.ask(WidgetRemoteAsk(call: .menuClick, x: 1, y: 1)) { _ in }
        renderer.revokeMenuGrant()
        XCTAssertNil(renderer.admitted(Self.event("contextmenu")), "a contextmenu after the chat menu opened")
        _ = spin(until: { answered }, timeout: 5)
    }

    private final class MainWatch {
        private var timer: Timer?
        private var last = CACurrentMediaTime()
        private(set) var worst: CFTimeInterval = 0

        func start() {
            last = CACurrentMediaTime()
            let timer = Timer(timeInterval: 0.001, repeats: true) { [weak self] _ in
                guard let self = self else {
                    return
                }
                let now = CACurrentMediaTime()
                self.worst = max(self.worst, now - self.last)
                self.last = now
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        func stop() {
            timer?.invalidate()
        }
    }

    private static func footprint() -> Int {
        testFootprintBytes()
    }

    func testAFloodOfTinyCallsKeepsTheMainThreadResponsive() throws {
        let (host, renderer) = try makeHost(counter)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        var died: String?
        renderer.onDied = { died = $0 }
        let receiver = renderer.receiver
        let watch = MainWatch()
        watch.start()
        let before = Self.footprint()
        let sent = expectation(description: "sent")
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<10_000 {
                autoreleasepool {
                switch index % 4 {
                case 0: receiver.message("{\"type\":\"frame\",\"time\":\(index)}")
                case 1: receiver.frame(index, slot: 0, width: 10, height: 10, top: 0, sizes: 0)
                case 2: receiver.diag("x", detail: "y")
                default: receiver.reset()
                }
                }
            }
            sent.fulfill()
        }
        wait(for: [sent], timeout: 30)
        _ = spin(until: { receiver.budget.pending.blocks == 0 }, timeout: 10)
        watch.stop()
        let grown = Self.footprint() - before
        print("FLOOD-TINY worst main block \(String(format: "%.1f", watch.worst * 1000)) ms, footprint +\(grown >> 20) MB, pending \(receiver.budget.pending), died \(died ?? "no")")
        XCTAssertLessThan(watch.worst, 0.25, "a flood of tiny calls froze the main thread")
        XCTAssertLessThan(grown, 64 << 20)
    }

    func testAFloodWhileTheMainThreadIsBusyTripsTheBudgetAndEndsTheService() throws {
        let (host, renderer) = try makeHost(counter)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        var died: String?
        renderer.onDied = { died = $0 }
        let receiver = renderer.receiver
        let before = Self.footprint()
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<10_000 {
                autoreleasepool {
                    receiver.message("{\"type\":\"frame\",\"time\":\(index)}")
                }
            }
            sent.signal()
        }
        XCTAssertEqual(sent.wait(timeout: .now() + 30), .success)
        XCTAssertLessThanOrEqual(receiver.budget.pending.blocks, WidgetMainBudget.maxBlocks, "the main queue backlog grew past the budget")
        let watch = MainWatch()
        watch.start()
        _ = spin(until: { died != nil && receiver.budget.pending.blocks == 0 }, timeout: 10)
        watch.stop()
        let grown = Self.footprint() - before
        print("FLOOD-BUSY worst main block \(String(format: "%.1f", watch.worst * 1000)) ms, footprint +\(grown >> 20) MB, died \(died ?? "no")")
        XCTAssertNotNil(died, "a flood past the budget is a service failure")
        XCTAssertTrue(receiver.budget.isTripped)
        XCTAssertLessThan(watch.worst, 0.25)
        XCTAssertLessThan(grown, 64 << 20)
    }

    func testFiftyLargeMessagesKeepTheMainThreadResponsive() throws {
        let (host, renderer) = try makeHost(counter)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        var died: String?
        renderer.onDied = { died = $0 }
        let receiver = renderer.receiver
        let padding = String(repeating: "a", count: WidgetRenderXPCInterface.maxMessageBytes - 64)
        let large = "{\"type\":\"result\",\"qid\":987654,\"result\":\"\(padding)\"}"
        XCTAssertLessThanOrEqual(large.utf8.count, WidgetRenderXPCInterface.maxMessageBytes)
        let watch = MainWatch()
        watch.start()
        let before = Self.footprint()
        let sent = expectation(description: "sent")
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<50 {
                autoreleasepool {
                    receiver.message(large)
                }
            }
            sent.fulfill()
        }
        wait(for: [sent], timeout: 120)
        _ = spin(until: { receiver.budget.pending.blocks == 0 }, timeout: 10)
        watch.stop()
        let grown = Self.footprint() - before
        print("FLOOD-LARGE worst main block \(String(format: "%.1f", watch.worst * 1000)) ms, footprint +\(grown >> 20) MB, pending \(receiver.budget.pending), died \(died ?? "no")")
        XCTAssertLessThan(watch.worst, 0.25, "large messages froze the main thread")
        XCTAssertLessThan(grown, 64 << 20)
    }

    func testAMenuNeedsARecentPressAndCleanTitles() throws {
        var shown = false
        RemoteWidgetRenderer.presentMenu = { _, _, _, completion in
            shown = true
            completion(0)
        }
        defer { RemoteWidgetRenderer.presentMenu = nil }
        let (host, renderer) = try makeHost(counter)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        let menu = WidgetRemoteMenu(items: [WidgetRemoteMenu.Item(kind: .option, title: "A", enabled: true, selected: false)], x: 1, top: 1, width: 10, height: 10)
        var answer: Int?
        renderer.received(menu: menu) { answer = $0 }
        XCTAssertEqual(answer, -1)
        XCTAssertFalse(shown, "a menu opened with no press behind it")
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        renderer.received(menu: menu) { answer = $0 }
        XCTAssertTrue(shown)
        XCTAssertEqual(answer, 0)
        let title = "\u{202E}evil\u{0007}" + String(repeating: "\u{1F600}", count: 300)
        let cleaned = WidgetRemoteMenu.cleanTitle(title)
        XCTAssertFalse(cleaned.unicodeScalars.contains { $0.value == 0x202E || $0.value == 7 })
        XCTAssertLessThanOrEqual(cleaned.utf16.count, WidgetRemoteMenu.maxTitle)
        XCTAssertTrue(cleaned.hasPrefix("evil"))
    }

    func testAWidgetPreparedOutOfAWindowHasItsFirstFrameReady() throws {
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.maximumHeight = 600
        options.visible = false
        let host = try WidgetHost(html: counter, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        let renderer = try XCTUnwrap(made)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.opaquePixels(renderer.snapshot()) > 100 }, timeout: 8), "a widget outside a window got no drawn first frame: frames \(renderer.framesShown), opaque \(self.opaquePixels(renderer.snapshot())), height \(host.diagnostics.height), rendered \(host.diagnostics.rendered), loaded \(host.diagnostics.loaded), nodes \(host.diagnostics.nodes), death \(renderer.deathReason ?? "none")")
        let resets = renderer.surfaceResets
        XCTAssertTrue(spin(until: { renderer.surfaceResets > resets }, timeout: 3), "a prepared widget kept drawing and holding surfaces after its first frame")
        window.contentView?.addSubview(host.view)
        XCTAssertNotNil(renderer.snapshot(), "the prepared frame is there when the widget goes on screen")
        let shown = renderer.framesShown
        XCTAssertTrue(spin(until: { renderer.framesShown > shown }, timeout: 5))
        host.destroy()
    }

    func testTheAppHearsWhenTheServiceGoesAway() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        var died: String?
        renderer.onDied = { died = $0 }
        rig.crash()
        XCTAssertTrue(spin(until: { died != nil }, timeout: 5), "the renderer never reported the lost service")
        XCTAssertNotNil(renderer.snapshot(), "the last frame stays while the widget is rebuilt")
        let destroyed = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        var quiet = true
        destroyed.onDied = { _ in quiet = false }
        destroyed.destroy()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(quiet, "closing a widget is not a lost service")
        host.destroy()
    }

    func testShowingAWidgetAgainNeverFlashesABlankFrame() throws {
        try showAgain(preparesOffscreen: false)
    }

    func testShowingAPreparedWidgetAgainNeverFlashesABlankFrame() throws {
        try showAgain(preparesOffscreen: true)
    }

    private func showAgain(preparesOffscreen: Bool) throws {
        let (host, renderer) = try makeHost(counter)
        renderer.preparesOffscreen = preparesOffscreen
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.opaquePixels(renderer.snapshot()) > 100 }))
        let full = opaquePixels(renderer.snapshot())
        for _ in 0 ..< 3 {
            renderer.setVisible(false)
            let resets = renderer.surfaceResets
            XCTAssertTrue(spin(until: { renderer.surfaceResets > resets }, timeout: 3))
            var worst = Int.max
            renderer.onFrame = { _ in
                worst = min(worst, self.opaquePixels(renderer.snapshot()))
            }
            let shown = renderer.framesShown
            renderer.setVisible(true)
            XCTAssertTrue(spin(until: { renderer.framesShown > shown }, timeout: 5))
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            renderer.onFrame = nil
            XCTAssertGreaterThan(worst, full / 2, "a frame shown after the widget came back was missing most of its content (\(worst) of \(full) pixels)")
        }
        host.destroy()
    }

    func testANarrowerBubbleLaysTheWidgetOutAgain() throws {
        let html = "<!DOCTYPE html><html><body style=\"margin:0\"><div id=\"bar\" style=\"height:40px;background:#ff0000\"></div></body></html>"
        let (host, renderer) = try makeHost(html)
        XCTAssertTrue(spin(until: { (self.pixel(renderer.snapshot(), x: 620, y: 40)?.red ?? 0) == 255 }), "the full-width bar didn't reach the right edge at 320 points")
        host.view.frame = NSRect(x: 0, y: 0, width: 240, height: 300)
        XCTAssertTrue(spin(until: {
            guard let image = renderer.snapshot(), image.size.width == 240 else {
                return false
            }
            return self.pixel(image, x: 470, y: 40)?.red == 255
        }, timeout: 5), "the widget wasn't laid out again at 240 points: \(String(describing: renderer.snapshot()?.size))")
        let element = self.element(agentState(renderer), id: "bar")
        XCTAssertEqual(element?.width, 240, "the bar follows the new width")
        host.destroy()
    }

    func testAThemeChangeRedrawsTheWidget() throws {
        let html = "<!DOCTYPE html><html><head><style>#box{height:40px;background:#ff0000}@media (prefers-color-scheme: dark){#box{background:#0000ff}}</style></head><body style=\"margin:0\"><div id=\"box\"></div></body></html>"
        let (host, renderer) = try makeHost(html)
        XCTAssertTrue(spin(until: { (self.pixel(renderer.snapshot(), x: 100, y: 40)?.red ?? 0) == 255 }), "the light box never showed")
        host.setTheme("dark")
        XCTAssertTrue(spin(until: {
            guard let image = renderer.snapshot(), let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let data = cgImage.dataProvider?.data else {
                return false
            }
            let bytes = [UInt8](data as Data)
            let offset = 40 * cgImage.bytesPerRow + 100 * 4
            return bytes[offset] == 255 && bytes[offset + 2] == 0
        }, timeout: 5), "the dark theme didn't reach the frame")
        host.destroy()
    }

    func testTheServiceDropsItsCachesWhenNoWidgetIsVisible() throws {
        WidgetRenderSession.purgeDelay = 0.2
        defer { WidgetRenderSession.purgeDelay = 5 }
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 }))
        let purges = WidgetRenderSession.purges
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(WidgetRenderSession.purges, purges, "caches were dropped while a widget was on screen")
        renderer.setVisible(false)
        XCTAssertTrue(spin(until: { WidgetRenderSession.purges > purges }, timeout: 3), "the caches stayed after every widget was hidden")
        renderer.setVisible(true)
        let shown = renderer.framesShown
        XCTAssertTrue(spin(until: { renderer.framesShown > shown }, timeout: 5), "the widget didn't draw again after the caches were dropped")
        XCTAssertGreaterThan(opaquePixels(renderer.snapshot()), 100)
        host.destroy()
    }

    func testTheAgentControlsTheRemoteWidget() throws {
        let (host, renderer) = try makeHost(counter)
        XCTAssertTrue(spin(until: { renderer.framesShown > 0 && self.element(self.agentState(renderer), id: "count") != nil }))
        let elements = agentState(renderer)?["elements"] as? [[String: Any]] ?? []
        let id = try XCTUnwrap(elements.first { $0["elementId"] as? String == "count" }?["id"] as? Int)
        var clicked: CGPoint?
        var done = false
        renderer.agentClick(element: id, point: nil) { point in
            clicked = point
            done = true
        }
        XCTAssertTrue(spin(until: { done }))
        XCTAssertNotNil(clicked)
        XCTAssertTrue(spin(until: { (self.agentState(renderer)?["text"] as? String)?.contains("Count 1") == true }, timeout: 10))
        host.destroy()
    }

    func testAServiceThatIsNotSandboxedRefusesToRender() throws {
        service.requiresSandbox = true
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        XCTAssertTrue(spin(until: { renderer.deathReason != nil }, timeout: 10))
        XCTAssertEqual(renderer.deathReason, "the widget render service is not sandboxed")
        renderer.destroy()
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool {
            return true
        }
    }

    private func shownColor(_ renderer: RemoteWidgetRenderer, atDocumentY y: CGFloat) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)? {
        guard let surface = renderer.shownSurface as? IOSurface else {
            return nil
        }
        let row = Int(((y - renderer.shownTop) * renderer.shownScale).rounded(.down))
        guard row >= 0, row < surface.height else {
            return nil
        }
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        guard surface.width > 40, WidgetSurfaceAllocation.acceptable(surface) else { return nil }
        let offset = row * surface.bytesPerRow + 40 * 4
        guard let bytes = SurfaceBytes.copy(surface, offset: offset, count: 4).map(Array.init) else { return nil }
        return (bytes[2], bytes[1], bytes[0], bytes[3])
    }

    func testAScrolledTallDocumentIsDrawnWhereItSaysAndCoversTheScreen() throws {
        let colors: [(red: UInt8, green: UInt8, blue: UInt8)] = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0), (255, 0, 255), (0, 255, 255)]
        let bands = colors.map { "<div style=\"height: 500px; background: rgb(\($0.red), \($0.green), \($0.blue))\"></div>" }.joined()
        let html = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>body { margin: 0; }</style></head><body>\(bands)</body></html>"
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.maximumHeight = 16384
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        let renderer = try XCTUnwrap(made)
        let scroll = NSScrollView(frame: try XCTUnwrap(window.contentView).bounds)
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 320, height: 3000))
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 3000)
        document.addSubview(host.view)
        XCTAssertTrue(spin(until: { self.shownColor(renderer, atDocumentY: 250).map { $0.red > 250 && $0.green < 5 } ?? false }))
        var checked = 0
        var visibleChecked = 0
        var blank: [String] = []
        var wrong: [String] = []
        renderer.onFrame = { [unowned self] number in
            let visible = scroll.contentView.bounds.minY ... scroll.contentView.bounds.maxY
            for y in stride(from: CGFloat(10), to: 3000, by: 50) where Int(y) % 500 > 20 && Int(y) % 500 < 480 {
                let color = self.shownColor(renderer, atDocumentY: y)
                if visible.contains(y) {
                    visibleChecked += 1
                    if color?.alpha != 255 {
                        blank.append("frame \(number) top \(renderer.shownTop) visible \(visible) y \(y)")
                    }
                }
                guard let color = color, color.alpha == 255 else {
                    continue
                }
                checked += 1
                let expected = colors[Int(y) / 500]
                if abs(Int(color.red) - Int(expected.red)) > 8 || abs(Int(color.green) - Int(expected.green)) > 8 || abs(Int(color.blue) - Int(expected.blue)) > 8 {
                    wrong.append("frame \(number) top \(renderer.shownTop) y \(y): \(color)")
                }
            }
        }
        for pass in 0 ..< 2 {
            for step in 0 ... 48 {
                let y = CGFloat(pass == 0 ? step : 48 - step) * 50
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                RunLoop.main.run(until: Date().addingTimeInterval(0.012))
                for sample in stride(from: y + 10, to: y + scroll.contentView.bounds.height, by: 50) where Int(sample) % 500 > 20 && Int(sample) % 500 < 480 {
                    visibleChecked += 1
                    if shownColor(renderer, atDocumentY: sample)?.alpha != 255 {
                        blank.append("step \(pass)/\(step) top \(renderer.shownTop) y \(sample)")
                    }
                }
            }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        renderer.onFrame = nil
        XCTAssertGreaterThan(checked, 200, "too few frames came while scrolling to check them")
        XCTAssertTrue(wrong.isEmpty, "frames were shown at the wrong height of the document: \(wrong.prefix(5)) (\(wrong.count) of \(checked) samples)")
        XCTAssertGreaterThan(visibleChecked, 500)
        XCTAssertTrue(blank.isEmpty, "parts of the document on screen were not drawn while scrolling: \(blank.prefix(5)) (\(blank.count) of \(visibleChecked) samples)")
        host.destroy()
        scroll.removeFromSuperview()
    }

    func testATallDocumentIsDrawnAroundWhatIsOnScreen() throws {
        let colors = ["#ff0000", "#00ff00", "#0000ff", "#ffff00", "#ff00ff", "#00ffff"]
        let bands = colors.map { "<div style=\"height: 500px; background: \($0)\"></div>" }.joined()
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>body { margin: 0; } #tap { position: absolute; left: 0; top: 2850px; width: 200px; height: 60px; }</style></head><body>
        \(bands)<button id="tap">Tap</button>
        <script>document.getElementById('tap').addEventListener('click', function () { document.getElementById('tap').textContent = 'Tapped'; });</script>
        </body></html>
        """
        var made: RemoteWidgetRenderer?
        var options = WidgetHost.Options()
        options.maximumHeight = 16384
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 320, options: options, rendererFactory: { _, theme, width in
            let renderer = RemoteWidgetRenderer(theme: theme, width: width)!
            made = renderer
            return renderer
        })
        let renderer = try XCTUnwrap(made)
        let scroll = NSScrollView(frame: try XCTUnwrap(window.contentView).bounds)
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 320, height: 3000))
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 3000)
        document.addSubview(host.view)
        XCTAssertTrue(spin(until: { self.shownColor(renderer, atDocumentY: 250).map { $0.red > 250 && $0.green < 5 } ?? false }), "the top of the document never showed: \(String(describing: shownColor(renderer, atDocumentY: 250)))")
        let surface = try XCTUnwrap(renderer.shownSurface)
        XCTAssertLessThan(CGFloat(surface.height) / renderer.shownScale, 2000, "the service drew the whole tall document instead of what is on screen")
        XCTAssertNil(shownColor(renderer, atDocumentY: 2900), "the bottom is not drawn while the top is on screen")

        scroll.contentView.scroll(to: NSPoint(x: 0, y: 2400))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(spin(until: { self.shownColor(renderer, atDocumentY: 2700).map { $0.green > 250 && $0.blue > 250 && $0.red < 5 } ?? false }, timeout: 10), "the scrolled-to part never showed: top \(renderer.shownTop), color \(String(describing: shownColor(renderer, atDocumentY: 2700)))")
        XCTAssertGreaterThan(renderer.shownTop, 0)
        XCTAssertTrue(shownColor(renderer, atDocumentY: 2250).map { $0.red > 250 && $0.blue > 250 && $0.green < 5 } ?? false, "the band above the screen edge is drawn in the margin")
        XCTAssertNil(renderer.snapshot(), "a part of a tall document is not a snapshot of it")

        let view = renderer.view
        let location = view.convert(NSPoint(x: 100, y: 2880), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown {
                view.mouseDown(with: event)
            } else {
                view.mouseUp(with: event)
            }
        }
        XCTAssertTrue(spin(until: { (self.agentState(renderer)?["text"] as? String)?.contains("Tapped") == true }, timeout: 10), "a click near the bottom of a tall document missed: \(String(describing: agentState(renderer)?["text"]))")

        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(spin(until: { renderer.shownTop == 0 && (self.shownColor(renderer, atDocumentY: 250).map { $0.red > 250 && $0.green < 5 } ?? false) }, timeout: 10), "scrolling back up never drew the top again")
        host.destroy()
        scroll.removeFromSuperview()
    }

    func testHostedLayerReuseVisibilityResetAndRemoval() throws {
        let stub = StubRenderService()
        let renderer = RemoteWidgetRenderer(channels: stub.rig.channels, theme: "light", width: 32, selectsTextByDefault: false)
        defer { renderer.destroy() }
        let window = try XCTUnwrap(self.window)
        let view = renderer.view
        let surfaces = try XCTUnwrap(view.layer?.sublayers?.last)
        window.contentView?.addSubview(view)
        var requests: [String] = []
        var layouts: [CGSize] = []
        var active: [Bool] = []
        weak var hosted: CALayer?
        renderer.surfaceLayer = { token in
            requests.append(token)
            guard token == "1" else { return nil }
            let layer = CALayer()
            layer.zPosition = 9
            hosted = layer
            return layer
        }
        renderer.surfaceLayout = { token, size, scale, visible in
            XCTAssertEqual(token, "1")
            XCTAssertEqual(scale, window.backingScaleFactor)
            layouts.append(size)
            active.append(visible)
        }
        var item = WidgetRemoteSurface(token: "1", rect: CGRect(x: 3, y: 5, width: 20, height: 10), active: true)
        func send(_ surfaces: [WidgetRemoteSurface]) {
            let count = layouts.count
            renderer.receiver.surfaces(WidgetRenderReplyEncoder.encode(surfaces))
            _ = spinMain(until: { layouts.count > count }, timeout: 1)
            XCTAssertEqual(layouts.count, count + 1)
        }
        autoreleasepool {
            send([item, item, WidgetRemoteSurface(token: "2", rect: item.rect, active: true)])
            XCTAssertEqual(renderer.hostedSurfaces, [item])
            XCTAssertTrue(hosted?.superlayer === surfaces)
            XCTAssertEqual(hosted?.zPosition, 0)
            XCTAssertEqual(hosted?.contentsScale, window.backingScaleFactor)
            item.x = 6
            send([item])
            XCTAssertEqual(hosted?.frame, item.rect)
            renderer.setVisible(false)
            renderer.setVisible(true)
            XCTAssertEqual(active, [true, true, false, true])
            renderer.receiver.reset()
            XCTAssertTrue(spinMain(until: { renderer.surfaceResets == 1 }, timeout: 1))
            XCTAssertTrue(hosted?.superlayer === surfaces)
            XCTAssertEqual(requests, ["1", "2"])
            send([])
            XCTAssertNil(hosted?.superlayer)
            XCTAssertEqual(layouts.last, .zero)
            XCTAssertEqual(active.last, false)
        }
        CATransaction.flush()
        _ = spinMain(until: { hosted == nil }, timeout: 1)
        XCTAssertNil(hosted)
        let factory = renderer.surfaceLayer
        send([item])
        renderer.surfaceLayer = nil
        XCTAssertEqual(layouts.last, .zero)
        XCTAssertTrue(renderer.hostedSurfaces.isEmpty)
        XCTAssertTrue(surfaces.sublayers?.isEmpty ?? true)
        renderer.surfaceLayer = factory
        send([item])
        let count = layouts.count
        renderer.destroy()
        renderer.destroy()
        XCTAssertEqual(layouts.count, count + 1)
        XCTAssertEqual(layouts.last, .zero)
        XCTAssertNil(hosted?.superlayer)
        XCTAssertNil(renderer.surfaceLayer)
    }

    func testA3DSurfaceIsPlacedInTheAppWhereTheServiceLaidItOut() throws {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>body { margin: 0; } #stage { margin-top: 40px; margin-left: 30px; width: 200px; height: 100px; } #drop { display: block; width: 120px; height: 40px; }</style></head><body>
        <div id="stage" data-tw3d="5"></div><button id="drop">Drop</button>
        <script>document.getElementById('drop').addEventListener('click', function () { document.getElementById('stage').remove(); });</script>
        </body></html>
        """
        let (host, renderer) = try makeHost(html)
        var layouts: [(token: String, size: CGSize, active: Bool)] = []
        let made = CALayer()
        renderer.surfaceLayout = { token, size, _, active in
            layouts.append((token, size, active))
        }
        renderer.surfaceLayer = { token in
            return token == "5" ? made : nil
        }
        XCTAssertTrue(spin(until: { renderer.hostedSurfaces.first?.rect == CGRect(x: 30, y: 40, width: 200, height: 100) }), "the service never reported the surface: \(renderer.hostedSurfaces)")
        XCTAssertTrue(made.superlayer === renderer.view.layer?.sublayers?.last, "the app's own layer hosts the surface")
        XCTAssertEqual(made.frame, CGRect(x: 30, y: 40, width: 200, height: 100))
        XCTAssertTrue(layouts.contains { $0.token == "5" && $0.size == CGSize(width: 200, height: 100) && $0.active })

        let id = try XCTUnwrap((agentState(renderer)?["elements"] as? [[String: Any]] ?? []).first { $0["elementId"] as? String == "drop" }?["id"] as? Int)
        var clicked = false
        renderer.agentClick(element: id, point: nil) { _ in clicked = true }
        XCTAssertTrue(spin(until: { clicked && renderer.hostedSurfaces.isEmpty && made.superlayer == nil }), "a removed element kept its surface: \(renderer.hostedSurfaces)")
        XCTAssertEqual(layouts.last?.token, "5")
        XCTAssertEqual(layouts.last?.size, .zero)
        host.destroy()
    }

    func testOnlyAnswersToTheHostsOwnQueriesWaitForHeldSizes() {
        XCTAssertEqual(RendererInbound(json: "{\"type\":\"result\",\"qid\":-1,\"result\":{\"innerWidth\":300}}")?.isHostQueryAnswer, true)
        XCTAssertEqual(RendererInbound(json: "{\"type\":\"result\",\"qid\":3,\"result\":null}")?.isHostQueryAnswer, false)
        XCTAssertEqual(RendererInbound(json: "{\"type\":\"size\",\"height\":100}")?.isHostQueryAnswer, false)
        XCTAssertNil(RendererInbound(json: "{\"type\":\"result\",\"qid\":-1"))
    }

    func testInputMessagesFromTheServiceAreBounded() {
        XCTAssertNil(WidgetRenderXPCInterface.decode(WidgetRemoteInput.self, from: Data(repeating: 32, count: WidgetRenderXPCInterface.maxMessageBytes + 1)))
        let input = WidgetRemoteInput(kind: .down, x: 10, y: 20, clickCount: 2, modifiers: 1 << 20)
        XCTAssertEqual(WidgetRenderXPCInterface.decode(WidgetRemoteInput.self, from: WidgetRenderXPCInterface.encode(input)), input)
    }

    func testAnimatedFramesUseASingleCARendererBeginFramePass() throws {
        let spinning = """
        <!doctype html><html><head><style>
        html,body{margin:0;height:120px;background:#fff}
        @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
        #box{width:60px;height:60px;background:#08f;animation:spin 0.4s linear infinite;}
        </style></head><body><div id="box"></div></body></html>
        """
        let (host, renderer) = try makeHost(spinning)
        defer { host.destroy() }
        XCTAssertTrue(spin(until: { renderer.framesShown >= 2 }, timeout: 10))
        let framesBefore = renderer.framesShown
        let callsBefore = WidgetFrameRing.beginFrameCalls
        let evaluationsBefore = WidgetFrameRing.renderEvaluations
        XCTAssertTrue(spin(until: { renderer.framesShown >= framesBefore + 6 }, timeout: 10))
        let frames = renderer.framesShown - framesBefore
        let calls = WidgetFrameRing.beginFrameCalls - callsBefore
        let evaluations = WidgetFrameRing.renderEvaluations - evaluationsBefore
        XCTAssertGreaterThanOrEqual(frames, 6)
        XCTAssertGreaterThanOrEqual(calls, frames)
        XCTAssertLessThanOrEqual(calls, evaluations, "expected at most one CARenderer beginFrame per evaluated tick, got \(calls) for \(evaluations) evaluations (\(frames) frames)")
    }

    private func decoded(_ rig: WidgetHelperRig, _ payload: Data = Data([1, 2, 3])) -> String? {
        let done = expectation(description: "decoded")
        var html: String?
        WidgetPayloadDecoder { rig.service }.decode(payload) {
            html = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return html
    }

    func testPayloadsShareOneHelperAndRecoverAfterACrash() throws {
        let rig = WidgetHelperRig()
        let page = try XCTUnwrap(WidgetRenderReply.payload("<div>ok</div>").encode())
        rig.helpers.handle(WidgetServiceHelper.name) { request, answer in
            XCTAssertEqual(WidgetRenderRequest(.decodePayload, body: request.payload), .decodePayload(payload: Data([1, 2, 3]), gzipOnly: false))
            answer(.reply(page))
        }
        for _ in 0 ..< 5 { XCTAssertEqual(decoded(rig), "<div>ok</div>") }
        XCTAssertEqual(rig.launches, 1)
        rig.helpers.handle(WidgetServiceHelper.name) { $1(.crash) }
        rig.crash()
        XCTAssertNil(decoded(rig))
        rig.helpers.handle(WidgetServiceHelper.name) { $1(.reply(page)) }
        XCTAssertEqual(decoded(rig), "<div>ok</div>")
        XCTAssertNil(decoded(rig, Data()))
        XCTAssertNil(decoded(rig, Data(count: WidgetPayloadDecoder.maximumBytes + 1)))
    }

    func testHostilePayloadRepliesAreRefused() {
        var oversized = IsolatedWriter()
        oversized.put(Data(count: WidgetPayloadDecoder.maximumBytes + 1))
        var invalidText = IsolatedWriter()
        invalidText.put(Data([0xff, 0xfe]))
        for reply in [Data(), Data([0, 0, 0, 0]), Data([0, 0, 0, 9, 65]), oversized.data, invalidText.data] {
            let rig = WidgetHelperRig()
            rig.helpers.handle(WidgetServiceHelper.name) { $1(.unchecked(reply)) }
            XCTAssertNil(decoded(rig))
        }
    }

    func testHostileRenderMessagesEndTheWidget() throws {
        func body(_ write: (inout IsolatedWriter) -> Void) -> Data {
            var writer = IsolatedWriter()
            write(&writer)
            return writer.data
        }
        let surface = IsolatedAttachments(surfaces: [makeTestSurface(32, 32)]), slot = body { $0.put(Int32(0)) }
        let hostile: [(kind: UInt16, body: Data, attachments: IsolatedAttachments)] = [
            (0, Data(), IsolatedAttachments()), (99, Data(), IsolatedAttachments()),
            (1, Data([1]), IsolatedAttachments()), (2, body { $0.put(Data([0xff])); $0.put("x") }, IsolatedAttachments()),
            (3, Data([0]), IsolatedAttachments()), (3, Data(), surface),
            (4, slot, IsolatedAttachments()), (4, slot + [0], surface), (4, slot, IsolatedAttachments(surfaces: [NSObject()])),
            (5, body { $0.put(Int64(1)); $0.put(Int32(0)) }, IsolatedAttachments()), (6, Data([0, 0, 1, 0]), IsolatedAttachments()),
            (8, Data(), IsolatedAttachments()),
        ]
        for (index, message) in hostile.enumerated() {
            let rig = WidgetHelperRig { channel in
                channel.send(message.kind, message.body, attachments: message.attachments)
                return IsolatedChannel.Handlers(onMessage: { _ in }, onEnd: {})
            }
            let renderer = RemoteWidgetRenderer(channels: rig.channels, theme: "light", width: 32, selectsTextByDefault: false)
            defer { renderer.destroy() }
            XCTAssertTrue(spin(until: { renderer.deathReason != nil }, timeout: 5), "\(index)")
            XCTAssertEqual(renderer.deathReason, "the widget render service sent an unreadable message", "\(index)")
            XCTAssertEqual(renderer.heldSurfaces, 0, "\(index)")
            XCTAssertEqual(rig.channels.openCount, 0, "\(index)")
        }
    }

    func testPrewarmInvalidationOfDroppedConnectionDoesNotClearReplacement() {
        let service = StubRenderService()
        let previous = RemoteWidgetRenderer.channels
        RemoteWidgetRenderer.channels = service.rig.channels
        defer {
            RemoteWidgetRenderer.dropWarmConnection()
            RemoteWidgetRenderer.channels = previous
        }
        RemoteWidgetRenderer.prewarm(width: 320)
        RemoteWidgetRenderer.dropWarmConnection()
        RemoteWidgetRenderer.prewarm(width: 320)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(RemoteWidgetRenderer.hasWarmConnection)
    }

    func testPrewarmForgetsALostHelper() {
        let service = StubRenderService()
        let previous = RemoteWidgetRenderer.channels
        RemoteWidgetRenderer.channels = service.rig.channels
        defer {
            RemoteWidgetRenderer.dropWarmConnection()
            RemoteWidgetRenderer.channels = previous
        }
        let seen = expectation(description: "prewarm received")
        service.onPrewarm = { seen.fulfill() }
        RemoteWidgetRenderer.prewarm(width: 320)
        XCTAssertTrue(RemoteWidgetRenderer.hasWarmConnection)
        wait(for: [seen], timeout: 2)
        service.rig.crash()
        _ = spinMain(until: { !RemoteWidgetRenderer.hasWarmConnection }, timeout: 2)
        XCTAssertFalse(RemoteWidgetRenderer.hasWarmConnection)
        XCTAssertEqual(service.rig.channels.openCount, 0)
    }

    private static func fillJSON(_ bytes: Int, prefix: String, unit: String, suffix: String) -> String {
        let n = (bytes - prefix.utf8.count - suffix.utf8.count - 4) / unit.utf8.count
        return prefix + String(repeating: unit, count: n) + "0" + suffix
    }

    private static func inboundEvent(_ type: String, trusted: Bool = true, detail: Int = 1) -> RendererInbound {
        RendererInbound(json: "{\"type\":\"event\",\"trusted\":\(trusted),\"ev\":{\"type\":\"\(type)\",\"detail\":\(detail)}}")!
    }

    func testADoubleClickMustFollowAClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        let now = CACurrentMediaTime()
        XCTAssertEqual(renderer.admit(Self.inboundEvent("pointerdown", detail: 2), now: now)?.trusted, true)
        XCTAssertNotEqual(renderer.admit(Self.inboundEvent("dblclick", detail: 2), now: now)?.trusted, true)
        XCTAssertEqual(renderer.admit(Self.inboundEvent("click", detail: 2), now: now)?.trusted, true)
        XCTAssertEqual(renderer.admit(Self.inboundEvent("dblclick", detail: 2), now: now)?.trusted, true)
    }

    func testParsedLiveBytesVersusEstimate() {
        let shapes: [(String, String)] = [
            ("slashes", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "/", count: 1 << 20) + "\"}"),
            ("non-ascii", "{\"type\":\"result\",\"qid\":1,\"result\":\"\u{00e9}" + String(repeating: "a", count: 1 << 20) + "\"}"),
            ("controls", "{\"type\":\"result\",\"qid\":1,\"result\":\"" + String(repeating: "\u{01}", count: 1 << 20) + "\"}"),
            ("[0] arrays", Self.fillJSON(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "[0],", suffix: "]}")),
            ("doubles", Self.fillJSON(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "1.1,", suffix: "]}")),
            ("bigdecimals", Self.fillJSON(1 << 20, prefix: "{\"type\":\"result\",\"qid\":1,\"result\":[", unit: "1.123456789012345678901234567890,", suffix: "]}")),
            ("12-char keys", "{\"type\":\"result\",\"qid\":1,\"result\":{" + (0..<(1 << 20) / 20).map { String(format: "\"k%011d\":0", $0) }.joined(separator: ",") + "}}"),
        ]
        for (name, json) in shapes {
            var held: [RendererInbound] = []
            let before = testLiveMallocBytes()
            for _ in 0..<4 { autoreleasepool { if let m = RendererInbound(json: json) { held.append(m) } } }
            let grown = testLiveMallocBytes() - before
            let estimate = RendererInbound.cost(of: json) * held.count
            if !held.isEmpty {
                XCTAssertLessThanOrEqual(Double(grown), Double(estimate) * 1.05, name)
            }
            held.removeAll()
        }
    }

    func testValidatorSizedOpsAreSentOffMain() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let json = "{\"type\":\"ops\",\"ops\":[{\"op\":\"t\",\"v\":\"" + String(repeating: "x", count: (32 << 20) - 64) + "\"}]}"
        var total: CFTimeInterval = 0
        for _ in 0..<5 {
            let t0 = CACurrentMediaTime()
            renderer.send(json)
            total += CACurrentMediaTime() - t0
        }
        XCTAssertLessThan(total / 5, 0.002)
    }

    func testWarmReceiverDropsOwnerlessCallbacks() {
        let receiver = Receiver()
        let state = WidgetRenderReplyEncoder.encode(WidgetRenderState())
        let surfaces = WidgetRenderReplyEncoder.encode([WidgetRemoteSurface]())
        for _ in 0..<1000 {
            receiver.state(state)
            receiver.surfaces(surfaces)
        }
        XCTAssertEqual(receiver.budget.pending.blocks, 0)
    }

    func testAMenuFloodGoesThroughTheBudget() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let data = WidgetRenderReplyEncoder.encode(WidgetRemoteMenu(items: [WidgetRemoteMenu.Item(kind: .option, title: "A", enabled: true, selected: false)], x: 1, top: 1, width: 10, height: 10))
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<200_000 { autoreleasepool { receiver.menu(data) { _ in } } }
            sent.signal()
        }
        XCTAssertEqual(sent.wait(timeout: .now() + 60), .success)
        let pending = receiver.budget.pending
        let worst = drainMainGap(1.5)
        XCTAssertTrue(receiver.budget.isTripped)
        XCTAssertLessThanOrEqual(pending.blocks, WidgetMainBudget.maxBlocks)
        XCTAssertLessThan(worst, 0.25)
    }

    func testLargeEventsAndResizesAreDroppedAndResultsArriveEncoded() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        receiver.message(Self.fillJSON(RemoteWidgetRenderer.maxPlainMessageBytes, prefix: "{\"type\":\"event\",\"ev\":{\"type\":\"pointermove\",\"a\":[", unit: "[0],", suffix: "]}}"))
        receiver.message(Self.fillJSON(256 << 10, prefix: "{\"type\":\"resize\",\"entries\":[", unit: "[0],", suffix: "]}"))
        XCTAssertEqual(receiver.budget.pending.blocks, 0)
        let result = Self.fillJSON(WidgetRenderXPCInterface.maxMessageBytes, prefix: "{\"type\":\"result\",\"qid\":5,\"result\":[", unit: "[0],", suffix: "]}")
        let inbound = try XCTUnwrap(RendererInbound(json: result))
        XCTAssertNotNil(inbound.encoded["result"])
        XCTAssertGreaterThan(RendererInbound.cost(of: result), result.utf8.count * 10)
    }

    func testMatchingQueryAnswersKeepTheMainThreadResponsive() throws {
        let html = "<div id='d'>a</div><script>var d=document.getElementById('d');setInterval(function(){for(var i=0;i<4;i++){d.style.height=(10+i)+'px';d.textContent='h'+d.offsetHeight;}},16);</script>"
        let (host, renderer) = try makeHost(html)
        defer { host.destroy() }
        _ = drainMainGap(10, until: { host.diagnostics.loaded && renderer.framesShown > 0 })
        let receiver = renderer.receiver
        let padding = Array(repeating: "[0]", count: ((1 << 20) - 128) / 4).joined(separator: ",")
        let before = Self.footprint()
        var worst: CFTimeInterval = 0
        for _ in 0..<6 {
            let qid = Mirror(reflecting: host).children.first { $0.label == "qid" }?.value as? Int ?? 0
            let answers = (qid ... qid + 3).map { "{\"type\":\"result\",\"qid\":\($0),\"result\":[\(padding),0]}" }
            XCTAssertLessThanOrEqual(RendererInbound.cost(of: answers[0]), WidgetMainBudget.maxBytes)
            DispatchQueue.global(qos: .userInitiated).async {
                for answer in answers { autoreleasepool { receiver.message(answer) } }
            }
            worst = max(worst, drainMainGap(0.6))
        }
        XCTAssertLessThan(worst, 0.25)
        XCTAssertLessThan(Self.footprint() - before, 256 << 20)
    }

    func testAStreamOfMessagesPastTheRateTripsTheBudget() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        let receiver = renderer.receiver
        let event = "{\"type\":\"event\",\"trusted\":false,\"ev\":{\"type\":\"pointermove\"}}"
        for _ in 0..<(WidgetInboundRate.maxMessagesPerSecond + 10) { receiver.message(event) }
        XCTAssertTrue(receiver.budget.isTripped)
        _ = drainMainGap(0.3)
    }

    func testAThreeSecondDragKeepsItsReleaseAndClick() throws {
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320))
        defer { renderer.destroy() }
        renderer.input(WidgetRemoteInput(kind: .down, x: 1, y: 1))
        XCTAssertEqual(renderer.admit(Self.inboundEvent("pointerdown"), now: CACurrentMediaTime())?.trusted, true)
        let end = Date().addingTimeInterval(3)
        var x = 1.0
        while Date() < end {
            x += 3
            renderer.input(WidgetRemoteInput(kind: .drag, x: x, y: 1))
            XCTAssertEqual(renderer.admit(Self.inboundEvent("pointermove"), now: CACurrentMediaTime())?.trusted, true)
            Thread.sleep(forTimeInterval: 0.25)
        }
        renderer.input(WidgetRemoteInput(kind: .up, x: x, y: 1))
        let now = CACurrentMediaTime()
        for type in ["pointerup", "mouseup", "click"] {
            XCTAssertEqual(renderer.admit(Self.inboundEvent(type), now: now)?.trusted, true, type)
        }
        XCTAssertEqual(renderer.admit(Self.inboundEvent("click"), now: now)?.trusted, false)
        XCTAssertEqual(renderer.admit(Self.inboundEvent("pointerup"), now: now + 2)?.trusted, false)
        XCTAssertNil(renderer.admit(Self.inboundEvent("pointerdown"), now: now + 2))
    }
}
