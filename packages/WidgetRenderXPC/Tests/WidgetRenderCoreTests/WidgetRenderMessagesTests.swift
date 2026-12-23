import Foundation
import XCTest
import WidgetRenderContract
import WidgetRenderCore

final class WidgetRenderMessagesTests: XCTestCase {
    private let html = "<div class='widget'><p>first display</p><p>first display</p></div><script>document.body.dataset.ready='yes'</script>"
    private let gzip = "H4sIAAAAAAACE23LMQ6AIAxA0auwscEFCneptJomKIRWDbfXwdH1530guVypqJr8LbSx+Qw9rzLUHIn2ihNi/2/xnTNoGdItUyvnzoeFpdEMhIbKFgYjzeQnq4f4yQcxrxC6dAAAAA=="

    private func repeatedGzip(_ count: Int, checksum: UInt32) -> Data {
        var bytes: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]
        var current: UInt8 = 0
        var filled = 0
        func write(_ code: Int, _ length: Int) {
            for shift in (0 ..< length).reversed() {
                current |= UInt8((code >> shift) & 1) << filled
                filled += 1
                if filled == 8 {
                    bytes.append(current)
                    current = 0
                    filled = 0
                }
            }
        }
        write(0b110, 3)
        for _ in 0 ..< 1 + (count - 1) % 258 { write(0x30 + 97, 8) }
        for _ in 0 ..< (count - 1) / 258 { write(0b11000101_00000, 13) }
        write(0, 7)
        if filled > 0 { bytes.append(current) }
        for value in [checksum, UInt32(count)] {
            for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> UInt32(shift))) }
        }
        return Data(bytes)
    }

    private func sliced(_ data: Data) -> Data {
        return (Data([0xaa, 0xbb]) + data).dropFirst(2)
    }

    func testOperationPayloadsAndVersionedEnvelopesRoundTripFromSlices() throws {
        let compressed = try XCTUnwrap(Data(base64Encoded: gzip))
        let requests: [WidgetRenderRequest] = [
            .decodePayload(payload: compressed, gzipOnly: false),
            .decodePayload(payload: compressed, gzipOnly: true),
            .setSize(width: 320.5, height: 480.25, scale: 2),
            .setViewport(top: 640, height: 500),
            .input(WidgetRemoteInput(kind: .down, x: 12.5, y: 34.25, clickCount: 2, modifiers: 1 << 20)),
            .input(WidgetRemoteInput(kind: .scroll, x: 50, y: 80, clickCount: 0, modifiers: 1 << 17, deltaX: -4.5, deltaY: 18.25, precise: true, phase: 2, momentumPhase: 4)),
            .renderFrame(sizes: 3),
            .acknowledge(frame: 0x0102_0304_0506_0708),
        ]

        for (index, request) in requests.enumerated() {
            let id = UInt64(100 + index)
            let (operation, body) = try XCTUnwrap(request.encode())
            XCTAssertEqual(WidgetRenderRequest(operation, body: sliced(body)), request)
            let wire = try XCTUnwrap(WidgetRenderWire.encodeRequest(request, id: id))
            let decoded = try XCTUnwrap(WidgetRenderWire.decodeRequest(sliced(wire)))
            XCTAssertEqual(decoded.id, id)
            XCTAssertEqual(decoded.request, request)
        }

        let ackEnvelope = try XCTUnwrap(WidgetRenderWire.encodeRequest(.acknowledge(frame: 7), id: 0x0102_0304_0506_0708))
        XCTAssertEqual(Array(ackEnvelope.prefix(20)), [
            0x57, 0x52, 0x50, 0x43,
            0x01, 0x01,
            0x00, 0x06,
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x00, 0x00, 0x00, 0x08,
        ])
    }

    func testRejectsTruncatedFramesUnknownVersionsExcessLengthsAndMismatchedReplies() throws {
        let frame = try XCTUnwrap(WidgetRenderFrame(number: 1, slot: 0, width: 16, height: 16, top: 0, scale: 2, sizes: 0, pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(repeating: 0x7f, count: 4096)))
        let samples: [Data] = [
            try XCTUnwrap(WidgetRenderWire.encodeRequest(.decodePayload(payload: Data([1, 2, 3]), gzipOnly: true), id: 1)),
            try XCTUnwrap(WidgetRenderWire.encodeRequest(.setSize(width: 300, height: 200, scale: 2), id: 2)),
            try XCTUnwrap(WidgetRenderWire.encodeRequest(.setViewport(top: 10, height: 100), id: 3)),
            try XCTUnwrap(WidgetRenderWire.encodeRequest(.input(WidgetRemoteInput(kind: .move, x: 1, y: 2)), id: 4)),
            try XCTUnwrap(WidgetRenderWire.encodeReply(.frame(frame), operation: .renderFrame, id: 5)),
        ]

        for sample in samples {
            for prefix in 0 ..< sample.count {
                XCTAssertNil(WidgetRenderEnvelope.decode(sample.prefix(prefix)))
            }
            XCTAssertNil(WidgetRenderEnvelope.decode(sample + Data([0])))
        }

        let base = try XCTUnwrap(WidgetRenderWire.encodeRequest(.acknowledge(frame: 1), id: 9))
        var wrongMagic = base
        wrongMagic[0] = 0x58
        XCTAssertNil(WidgetRenderEnvelope.decode(wrongMagic))

        for badVersion: UInt8 in [0, 2, 255] {
            var mutated = base
            mutated[4] = badVersion
            XCTAssertNil(WidgetRenderEnvelope.decode(mutated))
        }

        for badKind: UInt8 in [0, 4, 255] {
            var mutated = base
            mutated[5] = badKind
            XCTAssertNil(WidgetRenderEnvelope.decode(mutated))
        }

        for badOperation: [UInt8] in [[0, 0], [0, 7], [255, 255]] {
            var mutated = base
            mutated[6] = badOperation[0]
            mutated[7] = badOperation[1]
            XCTAssertNil(WidgetRenderEnvelope.decode(mutated))
        }

        var oversizedLength = base
        oversizedLength[19] = 9
        XCTAssertNil(WidgetRenderEnvelope.decode(oversizedLength + Data([0])))

        var nonEmptyRejected = WidgetRenderWire.encodeRejected(operation: .decodePayload, id: 9)
        nonEmptyRejected[19] = 1
        XCTAssertNil(WidgetRenderEnvelope.decode(nonEmptyRejected + Data([0])))

        let payloadRequest = WidgetRenderRequest.decodePayload(payload: Data([1]), gzipOnly: false)
        let ackReply = try XCTUnwrap(WidgetRenderWire.encodeReply(.acknowledged, operation: .input, id: 1))
        XCTAssertNil(WidgetRenderWire.decodeReply(ackReply, for: payloadRequest, id: 1))
        let goodPayloadReply = try XCTUnwrap(WidgetRenderWire.encodeReply(.payload("<div>ok</div>"), operation: .decodePayload, id: 1))
        XCTAssertNil(WidgetRenderWire.decodeReply(goodPayloadReply, for: payloadRequest, id: 2))
    }

    func testCompressedWidgetRoundTripsAndAcknowledgesOneFrameOverWire() throws {
        var drawnSlots: [Int] = []
        let session = WidgetRenderHelperSession { stage, slot in
            drawnSlots.append(slot)
            let pixels = stage.pixelSize
            let stride = pixels.width * 4 + 32
            return (stride, Data(repeating: UInt8(slot + 1), count: stride * pixels.height))
        }

        let compressed = try XCTUnwrap(Data(base64Encoded: gzip))
        let payloadReq = WidgetRenderRequest.decodePayload(payload: compressed, gzipOnly: true)
        let payloadWire = try XCTUnwrap(WidgetRenderWire.encodeRequest(payloadReq, id: 10))
        let payloadReplyWire = try XCTUnwrap(session.handle(payloadWire))
        XCTAssertEqual(WidgetRenderWire.decodeReply(payloadReplyWire, for: payloadReq, id: 10), .payload(html))

        var clientFrames = WidgetClientFrames()
        let sizeReq = WidgetRenderRequest.setSize(width: 300, height: 100, scale: 2)
        let sizeReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(sizeReq, id: 11))))
        guard case let .canvas(pixelWidth, pixelHeight, slotCount)? = WidgetRenderWire.decodeReply(sizeReplyWire, for: sizeReq, id: 11) else {
            return XCTFail("expected canvas reply")
        }
        XCTAssertEqual(pixelWidth, 600)
        XCTAssertEqual(pixelHeight, 256)
        XCTAssertEqual(slotCount, WidgetRenderLimits.initialSlots)
        XCTAssertTrue(clientFrames.applyCanvas(pixelWidth: pixelWidth, pixelHeight: pixelHeight, slots: slotCount))

        let inputEvent = WidgetRemoteInput(kind: .down, x: 24, y: 18, clickCount: 1, modifiers: 1 << 20)
        let inputReq = WidgetRenderRequest.input(inputEvent)
        let inputReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(inputReq, id: 12))))
        XCTAssertEqual(WidgetRenderWire.decodeReply(inputReplyWire, for: inputReq, id: 12), .acknowledged)
        XCTAssertEqual(session.inputs, [inputEvent])

        let renderReq = WidgetRenderRequest.renderFrame(sizes: 1)
        let renderReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(renderReq, id: 13))))
        guard case let .frame(firstFrame)? = WidgetRenderWire.decodeReply(renderReplyWire, for: renderReq, id: 13) else {
            return XCTFail("expected rendered frame")
        }
        XCTAssertEqual(firstFrame.number, 1)
        XCTAssertEqual(firstFrame.slot, 0)
        let geometry = try XCTUnwrap(clientFrames.acceptFrame(firstFrame))
        XCTAssertEqual(geometry.scale, 2)
        XCTAssertEqual(geometry.shownSize.width, 300)
        XCTAssertEqual(geometry.shownSize.height, 100)
        XCTAssertTrue(clientFrames.markDisplayed(frame: firstFrame.number))
        XCTAssertEqual(clientFrames.displayedSlot, 0)

        let ackReq = WidgetRenderRequest.acknowledge(frame: firstFrame.number)
        let ackReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(ackReq, id: 14))))
        XCTAssertEqual(WidgetRenderWire.decodeReply(ackReplyWire, for: ackReq, id: 14), .acknowledged)

        let secondReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(renderReq, id: 15))))
        guard case let .frame(secondFrame)? = WidgetRenderWire.decodeReply(secondReplyWire, for: renderReq, id: 15) else {
            return XCTFail("expected second rendered frame")
        }
        XCTAssertEqual(secondFrame.number, 2)
        XCTAssertEqual(secondFrame.slot, 1)
        XCTAssertNotNil(clientFrames.acceptFrame(secondFrame))
        XCTAssertTrue(clientFrames.markDisplayed(frame: secondFrame.number))
        let secondAck = WidgetRenderRequest.acknowledge(frame: secondFrame.number)
        XCTAssertEqual(WidgetRenderWire.decodeReply(try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(secondAck, id: 16)))), for: secondAck, id: 16), .acknowledged)

        let thirdReplyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(renderReq, id: 17))))
        guard case let .frame(thirdFrame)? = WidgetRenderWire.decodeReply(thirdReplyWire, for: renderReq, id: 17) else {
            return XCTFail("expected third rendered frame reusing freed slot 0")
        }
        XCTAssertEqual(thirdFrame.number, 3)
        XCTAssertEqual(thirdFrame.slot, 0)
        XCTAssertEqual(drawnSlots, [0, 1, 0])
    }

    func testRejectsTruncatedGzipExcessiveExpansionShortBuffersAndDuplicateAcknowledgements() throws {
        var nextBufferBytes: Int?
        let session = WidgetRenderHelperSession { stage, _ in
            let pixels = stage.pixelSize
            let stride = pixels.width * 4
            let length = nextBufferBytes ?? (stride * pixels.height)
            return (stride, Data(count: length))
        }

        let compressed = try XCTUnwrap(Data(base64Encoded: gzip))
        for prefix in 1 ..< compressed.count {
            let truncatedReq = WidgetRenderRequest.decodePayload(payload: compressed.prefix(prefix), gzipOnly: true)
            let replyWire = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(truncatedReq, id: UInt64(prefix)))))
            XCTAssertEqual(WidgetRenderEnvelope.decode(replyWire)?.kind, .rejected)
            XCTAssertNil(WidgetRenderWire.decodeReply(replyWire, for: truncatedReq, id: UInt64(prefix)))
        }

        let bomb = repeatedGzip(WidgetRenderLimits.maxPayloadBytes + 1, checksum: 0x269ea089)
        let bombReq = WidgetRenderRequest.decodePayload(payload: bomb, gzipOnly: true)
        let bombReply = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(bombReq, id: 500))))
        XCTAssertEqual(WidgetRenderEnvelope.decode(bombReply)?.kind, .rejected)
        XCTAssertNil(WidgetRenderWire.decodeReply(bombReply, for: bombReq, id: 500))
        XCTAssertNil(WidgetRenderRequest.decodePayload(payload: Data(count: WidgetRenderLimits.maxPayloadBytes + 1), gzipOnly: false).encode())

        _ = session.handle(.setSize(width: 32, height: 32, scale: 1))
        nextBufferBytes = 32 * 128 * 4 - 1
        let renderReq = WidgetRenderRequest.renderFrame(sizes: 0)
        let shortReply = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(renderReq, id: 501))))
        XCTAssertEqual(WidgetRenderEnvelope.decode(shortReply)?.kind, .rejected)
        XCTAssertEqual(session.slots.count, WidgetRenderLimits.initialSlots)

        XCTAssertNil(WidgetRenderFrame(number: 1, slot: 0, width: 32, height: 32, top: 0, scale: 1, sizes: 0, pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(count: 4095)))
        XCTAssertNil(WidgetRenderFrame(number: 1, slot: 0, width: 32, height: 32, top: 0, scale: 2, sizes: 0, pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(count: 4096)))
        XCTAssertNil(WidgetRenderFrame(number: 1, slot: 4, width: 32, height: 32, top: 0, scale: 1, sizes: 0, pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(count: 4096)))
        XCTAssertNil(WidgetRenderFrame(number: 0, slot: 0, width: 32, height: 32, top: 0, scale: 1, sizes: 0, pixelWidth: 32, pixelHeight: 32, bytesPerRow: 128, pixels: Data(count: 4096)))

        nextBufferBytes = nil
        let validReply = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(renderReq, id: 502))))
        guard case let .frame(frame)? = WidgetRenderWire.decodeReply(validReply, for: renderReq, id: 502) else {
            return XCTFail("expected valid frame after short buffer rejection")
        }
        XCTAssertEqual(frame.number, 1)

        var clientFrames = WidgetClientFrames()
        XCTAssertNil(clientFrames.acceptFrame(frame))
        XCTAssertTrue(clientFrames.applyCanvas(pixelWidth: frame.pixelWidth, pixelHeight: frame.pixelHeight, slots: WidgetRenderLimits.initialSlots))
        let unownedSlotFrame = try XCTUnwrap(WidgetRenderFrame(number: 1, slot: 2, width: frame.width, height: frame.height, top: 0, scale: 1, sizes: 0, pixelWidth: frame.pixelWidth, pixelHeight: frame.pixelHeight, bytesPerRow: frame.bytesPerRow, pixels: frame.pixels))
        XCTAssertNil(clientFrames.acceptFrame(unownedSlotFrame))
        XCTAssertNotNil(clientFrames.acceptFrame(frame))
        XCTAssertNil(clientFrames.acceptFrame(frame))

        let ackReq = WidgetRenderRequest.acknowledge(frame: 1)
        let firstAck = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(ackReq, id: 503))))
        XCTAssertEqual(WidgetRenderWire.decodeReply(firstAck, for: ackReq, id: 503), .acknowledged)

        let duplicateAck = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(ackReq, id: 504))))
        XCTAssertEqual(WidgetRenderEnvelope.decode(duplicateAck)?.kind, .rejected)
        XCTAssertNil(WidgetRenderWire.decodeReply(duplicateAck, for: ackReq, id: 504))

        let unknownAckReq = WidgetRenderRequest.acknowledge(frame: 99)
        let unknownAck = try XCTUnwrap(session.handle(try XCTUnwrap(WidgetRenderWire.encodeRequest(unknownAckReq, id: 505))))
        XCTAssertEqual(WidgetRenderEnvelope.decode(unknownAck)?.kind, .rejected)
    }

    func testDisconnectReclaimsOutstandingSlotsAndKeepsMonotonicFrameSequence() throws {
        let session = WidgetRenderHelperSession { stage, _ in
            let pixels = stage.pixelSize
            let stride = pixels.width * 4
            return (stride, Data(count: stride * pixels.height))
        }

        _ = session.handle(.setSize(width: 64, height: 64, scale: 1))
        var clientFrames = WidgetClientFrames()
        XCTAssertTrue(clientFrames.applyCanvas(pixelWidth: 64, pixelHeight: 128, slots: WidgetRenderLimits.initialSlots))

        for expected in 1 ... WidgetRenderLimits.slots {
            guard case let .frame(frame)? = session.handle(.renderFrame(sizes: 0)) else {
                return XCTFail("expected frame \(expected)")
            }
            XCTAssertEqual(frame.number, expected)
            XCTAssertEqual(frame.slot, expected - 1)
            XCTAssertNotNil(clientFrames.acceptFrame(frame))
        }
        XCTAssertNil(session.handle(.renderFrame(sizes: 0)))

        session.disconnect()
        clientFrames.resetSlots()
        XCTAssertEqual(session.slots.count, 0)
        XCTAssertNil(session.stage)
        XCTAssertNil(session.handle(.acknowledge(frame: 4)))

        _ = session.handle(.setSize(width: 64, height: 64, scale: 1))
        XCTAssertTrue(clientFrames.applyCanvas(pixelWidth: 64, pixelHeight: 128, slots: WidgetRenderLimits.initialSlots))
        guard case let .frame(reopened)? = session.handle(.renderFrame(sizes: 0)) else {
            return XCTFail("expected frame after reconnect")
        }
        XCTAssertEqual(reopened.slot, 0)
        XCTAssertEqual(reopened.number, WidgetRenderLimits.slots + 1)
        let staleBeforeDisconnect = try XCTUnwrap(WidgetRenderFrame(number: 4, slot: 0, width: 64, height: 64, top: 0, scale: 1, sizes: 0, pixelWidth: 64, pixelHeight: 128, bytesPerRow: 256, pixels: Data(count: 256 * 128)))
        XCTAssertNil(clientFrames.acceptFrame(staleBeforeDisconnect))
        XCTAssertNotNil(clientFrames.acceptFrame(reopened))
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

    func testSharedSurfaceSlotOwnershipAndBusySlotGrowth() throws {
        var busySlots: Set<Int> = [0]
        let session = WidgetRenderHelperSession(draw: { stage, _ in
            let pixels = stage.pixelSize
            let stride = pixels.width * 4
            return (stride, Data(count: stride * pixels.height))
        }, slotBusy: { busySlots.contains($0) })

        _ = session.handle(.setSize(width: 64, height: 64, scale: 1))
        guard case let .frame(first)? = session.handle(.renderFrame(sizes: 0)) else {
            return XCTFail("expected slot 1 while slot 0 is busy")
        }
        XCTAssertEqual(first.slot, 1)
        XCTAssertEqual(first.number, 1)

        guard case let .frame(grown)? = session.handle(.renderFrame(sizes: 0)) else {
            return XCTFail("expected growth to slot 2 while slot 0 is busy and slot 1 is unacknowledged")
        }
        XCTAssertEqual(grown.slot, 2)
        XCTAssertEqual(grown.number, 2)
        busySlots.removeAll()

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
