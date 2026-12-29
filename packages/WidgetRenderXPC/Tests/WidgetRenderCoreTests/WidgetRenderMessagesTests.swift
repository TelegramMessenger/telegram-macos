import Foundation
import XCTest
import WidgetRenderContract
import WidgetRenderCore

final class WidgetRenderMessagesTests: XCTestCase {
    func testRequestsSurviveARoundTripAndRefuseDamagedBytes() throws {
        let requests: [WidgetRenderRequest] = [
            .decodePayload(payload: Data([1, 2, 3]), gzipOnly: false),
            .decodePayload(payload: Data([1, 2, 3]), gzipOnly: true),
            .input(WidgetRemoteInput(kind: .down, x: 12.5, y: 34.25, clickCount: 2, modifiers: 1 << 20)),
            .input(WidgetRemoteInput(kind: .scroll, x: 50, y: 80, clickCount: 0, modifiers: 1 << 17, deltaX: -4.5, deltaY: 18.25, precise: true, phase: 2, momentumPhase: 4)),
        ]
        for request in requests {
            let (operation, body) = try XCTUnwrap(request.encode())
            XCTAssertEqual(WidgetRenderRequest(operation, body: (Data([0xaa, 0xbb]) + body).dropFirst(2)), request)
            for count in 0 ..< body.count { XCTAssertNil(WidgetRenderRequest(operation, body: body.prefix(count))) }
            XCTAssertNil(WidgetRenderRequest(operation, body: body + Data([0])))
            if case let .input(input) = request {
                XCTAssertEqual(WidgetRenderWire.encodeInput(input), body)
                XCTAssertEqual(WidgetRenderWire.decodeInput(body), input)
                for kind: UInt8 in [0, 7, 255] { XCTAssertNil(WidgetRenderWire.decodeInput(Data([kind]) + body.dropFirst())) }
            }
        }
        XCTAssertNil(WidgetRenderRequest.decodePayload(payload: Data(), gzipOnly: false).encode())
        XCTAssertNil(WidgetRenderRequest.decodePayload(payload: Data(count: WidgetRenderLimits.maxPayloadBytes + 1), gzipOnly: false).encode())
    }

    func testAPageIsAcceptedOnlyWholeAndOnlyForItsRequest() throws {
        let request = WidgetRenderRequest.decodePayload(payload: Data([1]), gzipOnly: false)
        let page = try XCTUnwrap(WidgetRenderReply.payload("<div>ok</div>").encode())
        XCTAssertEqual(request.decodeReply(page), .payload("<div>ok</div>"))
        XCTAssertEqual(request.decodeReply((Data([0xaa, 0xbb]) + page).dropFirst(2)), .payload("<div>ok</div>"))
        XCTAssertTrue(request.acceptsReply(page))
        for damaged in (0 ..< page.count).map({ Data(page.prefix($0)) }) + [page + Data([0]), Data([0, 0, 0, 0])] { XCTAssertFalse(request.acceptsReply(damaged)) }
        XCTAssertFalse(WidgetRenderRequest.input(WidgetRemoteInput(kind: .move, x: 1, y: 2)).acceptsReply(page))
        XCTAssertNil(WidgetRenderReply.payload("").encode())
        XCTAssertNil(WidgetRenderReply.payload(String(repeating: "x", count: WidgetRenderLimits.maxPayloadBytes + 1)).encode())
    }

    func testPortableStageWindowingInputBoundsAndStartupContentGate() {
        var tall = WidgetRenderStageLayout(width: 320, height: 3000, scale: 2)
        XCTAssertTrue(tall.isWindowed())
        XCTAssertEqual(tall.canvasWidth, 320)
        XCTAssertEqual(tall.canvasHeight, 2560)
        XCTAssertEqual(tall.top, 0)
        XCTAssertTrue(tall.setViewport(top: 100, height: 600))
        XCTAssertEqual(tall.canvasHeight, 1664)
        XCTAssertEqual(tall.top, 0)
        XCTAssertFalse(tall.setViewport(top: 120, height: 600))
        XCTAssertEqual(tall.top, 0)
        XCTAssertFalse(tall.setViewport(top: 2400, height: 600))
        XCTAssertGreaterThan(tall.top, 0)
        XCTAssertTrue(tall.resize(width: 320, height: 3000, scale: 3))
        XCTAssertEqual(tall.pixelSize.width, 960)
        XCTAssertFalse(tall.resize(width: .nan, height: 100, scale: 2))
        XCTAssertFalse(tall.resize(width: 5000, height: 100, scale: 2))
        XCTAssertFalse(tall.resize(width: 300, height: 100, scale: 5))
        XCTAssertFalse(tall.setViewport(top: 0, height: 0))

        XCTAssertNil(WidgetRenderWire.encodeInput(WidgetRemoteInput(kind: .move, x: .nan, y: 0)))
        XCTAssertNil(WidgetRenderWire.encodeInput(WidgetRemoteInput(kind: .scroll, x: 0, y: 0, deltaX: .infinity, deltaY: 0)))
        XCTAssertNil(WidgetRenderWire.encodeInput(WidgetRemoteInput(kind: .down, x: 0, y: 0, clickCount: -1)))

        var gate = WidgetRenderStartupGate()
        XCTAssertTrue(gate.waitsForContent)
        gate.receive("{\"type\":\"theme\",\"theme\":\"dark\"}")
        gate.receive("{\"type\":\"beginTask\"}")
        gate.receive("{\"type\":\"beginTask\"}")
        gate.receive(" { \"ops\" : [], \"type\" : \"ops\" } ")
        gate.receive("{\"type\":\"endTask\"}")
        XCTAssertTrue(gate.waitsForContent)
        gate.receive("{\"type\":\"endTask\"}")
        XCTAssertFalse(gate.waitsForContent)

        gate.reset()
        XCTAssertTrue(gate.waitsForContent)
        gate.receive("{\"type\":\"beginTask\"}")
        gate.receive("{\"type\":\"query\",\"qid\":1}")
        XCTAssertFalse(gate.waitsForContent)
    }

    func testFramesAreAcceptedOnlyInOrderAndOnTheirOwnSlot() {
        var sharedClient = WidgetClientFrames()
        XCTAssertFalse(sharedClient.registerSlot(-1, pixelWidth: 64, pixelHeight: 64, bytesPerRow: 256, allocationBytes: 16384))
        XCTAssertFalse(sharedClient.registerSlot(0, pixelWidth: 64, pixelHeight: 64, bytesPerRow: 256, allocationBytes: 16383))
        XCTAssertTrue(sharedClient.registerSlot(0, pixelWidth: 64, pixelHeight: 64, bytesPerRow: 256, allocationBytes: 16384))
        XCTAssertNil(sharedClient.acceptFrame(number: 1, slot: 1, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNil(sharedClient.acceptFrame(number: 0, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNil(sharedClient.acceptFrame(number: 1, slot: 0, width: 64, height: 64, top: 0, sizes: -1))
        XCTAssertNotNil(sharedClient.acceptFrame(number: 2, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNil(sharedClient.acceptFrame(number: 2, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNil(sharedClient.acceptFrame(number: 1, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        sharedClient.resetSlots()
        XCTAssertNil(sharedClient.acceptFrame(number: 3, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertTrue(sharedClient.registerSlot(0, pixelWidth: 64, pixelHeight: 64, bytesPerRow: 256, allocationBytes: 16384))
        XCTAssertNil(sharedClient.acceptFrame(number: 2, slot: 0, width: 64, height: 64, top: 0, sizes: 0))
        XCTAssertNotNil(sharedClient.acceptFrame(number: 3, slot: 0, width: 64, height: 64, top: 0, sizes: 1))
    }
}
