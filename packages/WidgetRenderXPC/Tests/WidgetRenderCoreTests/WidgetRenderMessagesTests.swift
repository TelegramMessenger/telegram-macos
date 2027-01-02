import Foundation
import PlatformServices
import XCTest
@_spi(WidgetRenderXPC) import WidgetRenderContract
import WidgetRenderCore

final class WidgetRenderMessagesTests: XCTestCase {
    func testScrollRegionsCodableAndHostedSurfacesLifecycle() throws {
        struct NativeState: Codable {
            let hasSelection: Bool
            let horizontalScrollRegions: [CGRect]
            let verticalScrollRegions: [CGRect]
        }
        let frames = [NSMakeRect(1.25, -3.5, -15, 48), CGRect()]
        let native = NativeState(hasSelection: true, horizontalScrollRegions: frames, verticalScrollRegions: [])
        let state = WidgetRenderState(hasSelection: true, horizontalScrollRegions: frames)
        let json = try JSONDecoder().decode(NativeState.self, from: JSONEncoder().encode(state))
        let plist = try PropertyListDecoder().decode(NativeState.self, from: PropertyListEncoder().encode(state))
        XCTAssertTrue(json.horizontalScrollRegions.elementsEqual(frames, by: NSEqualRects))
        XCTAssertTrue(plist.horizontalScrollRegions.elementsEqual(frames, by: NSEqualRects))
        XCTAssertEqual(try JSONDecoder().decode(WidgetRenderState.self, from: JSONEncoder().encode(native)), state)
        XCTAssertEqual(try PropertyListDecoder().decode(WidgetRenderState.self, from: PropertyListEncoder().encode(native)), state)
        func decode(_ region: String) throws -> WidgetRenderState {
            try JSONDecoder().decode(WidgetRenderState.self, from: Data(#"{"hasSelection":false,"horizontalScrollRegions":[],"verticalScrollRegions":[\#(region)]}"#.utf8))
        }
        for region in ["[[0],[1,2]]", "[[0,0],[1]]", "[0,0,1,2]", "[[1,2],[null,4]]"] {
            XCTAssertThrowsError(try decode(region))
        }
        XCTAssertEqual(try decode("[[0,0,3],[1,2,4],[5,6]]"), try decode("[[0,0],[1,2]]"))

        final class Target { var frame = CGRect() }
        let host = WidgetHostedSurfaces<Target>()
        var events: [String] = []
        weak var target: Target?
        func place(_ list: [WidgetRemoteSurface], visible: Bool = true) -> [WidgetRemoteSurface] {
            host.place(list, visible: { visible }, make: {
                guard $0 != "2" else { return nil }
                let layer = Target()
                target = layer
                return layer
            }, remove: { _ in events.append("detach") }, position: { $0.frame = $1 }, layout: { events.append("\($0):\($2)") })
        }
        var first = WidgetRemoteSurface(token: "1", rect: CGRect(x: 1, y: 2, width: 20, height: 10), active: true)
        XCTAssertEqual(place([WidgetRemoteSurface(token: "2", rect: first.rect, active: true), first]), [first])
        first.x = 12.5
        XCTAssertEqual(place([first], visible: false), [first])
        XCTAssertEqual(target?.frame, first.rect)
        XCTAssertEqual(place([]), [])
        XCTAssertNil(target)
        XCTAssertEqual(events, ["1:true", "1:false", "detach", "1:false"])
    }

    func testRustBridgeHappyAndFailurePaths() throws {
        let decode = WidgetRenderRequest.decodePayload(payload: Data([1, 2, 3]), gzipOnly: true)
        let (op, body) = try XCTUnwrap(decode.encode())
        XCTAssertEqual(WidgetRenderRequest(op, body: (Data([0xaa, 0xbb]) + body).dropFirst(2)), decode)
        XCTAssertNil(WidgetRenderRequest(op, body: body.dropLast()))
        let input = WidgetRemoteInput(kind: .scroll, x: 50, y: 80, modifiers: 1 << 17, deltaX: -4.5, deltaY: 18.25, precise: true, phase: 2, momentumPhase: 4)
        XCTAssertEqual(WidgetRenderWire.decodeInput(try XCTUnwrap(WidgetRenderWire.encodeInput(input))), input)
        XCTAssertNil(WidgetRenderWire.encodeInput(WidgetRemoteInput(kind: .move, x: .nan, y: 0)))
        let page = try XCTUnwrap(WidgetRenderReply.payload("<div>ok</div>").encode())
        XCTAssertEqual(decode.decodeReply((Data([0xaa, 0xbb]) + page).dropFirst(2)), .payload("<div>ok</div>"))
        XCTAssertNil(WidgetRenderRequest.input(input).decodeReply(page))
        var stage = WidgetRenderStageLayout(width: 320, height: 3000, scale: 2)
        XCTAssertTrue(stage.setViewport(top: 100, height: 600))
        XCTAssertFalse(stage.resize(width: .nan, height: 100, scale: 2))
        var gate = WidgetRenderStartupGate()
        gate.receive("{\"type\":\"beginTask\"}")
        gate.receive(" { \"ops\" : [], \"type\" : \"ops\" } ")
        gate.receive("{\"type\":\"endTask\"}")
        XCTAssertFalse(gate.waitsForContent)
        var frames = WidgetClientFrames()
        XCTAssertTrue(frames.registerSlot(0, pixelWidth: 64, pixelHeight: 64, bytesPerRow: 256, allocationBytes: 16384))
        XCTAssertNotNil(frames.acceptFrame(number: 2, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNil(frames.acceptFrame(number: 1, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        var trust = WidgetInputTrust()
        XCTAssertEqual(trust.admit(type: "event", eventType: "pointerdown", trusted: true, now: 10), .drop)
        trust.receive(.down, now: 10)
        XCTAssertEqual(trust.admit(type: "event", eventType: "pointerdown", trusted: true, now: 10), .deliver)
        var rate = WidgetInboundRate()
        XCTAssertTrue(rate.allows(WidgetInboundRate.maxBytesPerSecond, now: 10))
        XCTAssertFalse(rate.allows(1, now: 10))
        let budget = WidgetMainBudget()
        XCTAssertTrue(budget.take(WidgetMainBudget.maxBytes))
        XCTAssertFalse(budget.take(1))
        var held = WidgetHeldSizes<String>()
        held.hold(size: "s1")
        XCTAssertTrue(held.hold(answer: "a1"))
        XCTAssertEqual(held.releaseSizes(upTo: 1), ["s1"])
        XCTAssertEqual(held.releaseAnswers(), ["a1"])
        let surface = WidgetRemoteSurface(token: "1", rect: NSMakeRect(1, 3, -5, -3), active: true)
        XCTAssertEqual(WidgetRemoteSurface.bounded([surface], within: CGSize(width: 10, height: 10)), [surface])
        XCTAssertEqual(WidgetRenderLimits.boundedText("é🎁!", bytes: 6), "é🎁")
        let menu = WidgetRemoteMenu(items: [.init(kind: .option, title: "A\u{202E}B", enabled: true, selected: false)], x: -5, top: 3.25, width: 99, height: 5.5)
        let shown = try XCTUnwrap(menu.presentation(within: CGSize(width: 25, height: 20), flipped: false))
        XCTAssertEqual(shown.anchor, CGRect(x: 0, y: 11.25, width: 25, height: 5.5))
        XCTAssertTrue(shown.menu.accepts(0))
        let frame = StageTestFrame(4096, 16384)
        var allocs = try [XCTUnwrap(WidgetSurfaceAllocation(frame, received: true)), XCTUnwrap(WidgetSurfaceAllocation(frame))]
        frame.width = 0
        XCTAssertEqual(allocs[0].width, 4096)
        XCTAssertEqual(frame.changes, ["clear", "sRGB", "sRGB"])
        let other = StageTestFrame(4096, 16384)
        XCTAssertNil(WidgetSurfaceAllocation(other))
        allocs.removeLast()
        XCTAssertNotNil(WidgetSurfaceAllocation(other))
        allocs.removeAll()
        let snap = StageTestFrame(300, 200)
        snap.bytesPerRow = 1280
        let geometry = try XCTUnwrap(WidgetFrameGeometry(width: 150, height: 10.25, top: 0, pixelWidth: 300, pixelHeight: 200))
        XCTAssertEqual(WidgetSnapshotLayout(try XCTUnwrap(WidgetSurfaceAllocation(snap)), geometry: geometry)?.byteCount, 21 * 1280)
        XCTAssertEqual(WidgetSurfaceLayout.pixelSize(width: 300.5, height: 200.5, scale: 2)?.width, 601)
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 32, height: 32, stride: 128, allocation: 4095))
        XCTAssertEqual(WidgetColorMatrix([1, 2, 3, 4, 0, -4, 0.5, -0.5, 0.25])?.rows.rows, [[1, 2, 3], [4, 0, -4], [0.5, -0.5, 0.25]])
        XCTAssertNil(WidgetColorMatrix([1, 0, 0, 0, 1, 0, 0, 0, 4.0.nextUp]))
    }
}
