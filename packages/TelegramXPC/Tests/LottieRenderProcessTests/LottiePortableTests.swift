import Foundation
import LottieRenderCore
import LottieRenderHelper
@testable import LottieRenderPortable
@testable import PlatformServices
import XCTest

final class LottiePortableTests: XCTestCase {
    private static let json = #"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[{"ty":4,"nm":"a","ip":0,"op":10,"st":0,"ks":{},"shapes":[{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[32,32]},"s":{"a":1,"k":[{"t":0,"s":[8,8],"i":{"x":[1],"y":[1]},"o":{"x":[0],"y":[0]}},{"t":9,"s":[64,64]}]},"r":{"a":0,"k":0}},{"ty":"fl","nm":"Fill","c":{"a":0,"k":[0,1,0,1]},"o":{"a":0,"k":100}},{"ty":"tr"}]}]}]}"#

    private func answer(_ gate: LottieMemoryGate, _ payload: LottiePayload, isCancelled: @escaping () -> Bool = { false }) throws -> Result<Data, IsolatedFailureCode> {
        gate.answer(IsolatedHelperRequest(id: 1, operation: payload.operation.id, payload: try XCTUnwrap(payload.encode()), timeLimit: 8), isCancelled: isCancelled)
    }

    private func open(_ gate: LottieMemoryGate, spaces: Int = 0) throws -> Result<Int64, IsolatedFailureCode> {
        try answer(gate, .open(input: Data((Self.json + String(repeating: " ", count: spaces)).utf8), options: JSONEncoder().encode(LottieRenderOptions()))).map { LottieOpenReply($0)?.id ?? 0 }
    }

    private func render(_ id: Int64, frame: Int32 = 5, count: Int32 = 1, side: Int32 = 128, colors: [LottieColorValue] = []) throws -> LottiePayload {
        .render(id: id, batch: try XCTUnwrap(LottieFrameBatch(frame: frame, count: count, step: 1, width: side, height: side, bytesPerRow: side * 4)), colors: colors, target: .reply)
    }

    private func pixels(_ gate: LottieMemoryGate, _ payload: LottiePayload) throws -> Data {
        try answer(gate, payload).get().dropLast(LottieRenderReply.timingBytes)
    }

    func testIdleAnimationsMakeRoomAndDrawTheSameAgain() throws {
        let gate = LottieMemoryGate(limit: 80 << 20), color = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 1, green: 0, blue: 0))
        let ids = try (0 ..< 60).map { _ in try open(gate).get() }
        for frame: Int32 in [2, 7] {
            for (index, id) in ids.enumerated() {
                let colors = index % 2 == 0 ? [] : [color], local = try XCTUnwrap(PortableLottieAnimation(json: Self.json))
                colors.forEach(local.setColor)
                XCTAssertEqual(try pixels(gate, render(id, frame: frame, side: 512, colors: colors)), local.renderedFrame(frame, width: 512, height: 512, bytesPerRow: 2048))
            }
        }
        XCTAssertLessThanOrEqual(gate.usage.live, (80 - 3) / 5)
    }

    func testFilesAndFramesThatCannotFitAreRefusedUntilOthersClose() throws {
        let gate = LottieMemoryGate(limit: 123 << 20, files: 4 << 20)
        var ids: [Int64] = []
        while case let .success(id) = try open(gate, spaces: 1 << 20) { ids.append(id) }
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(try open(gate, spaces: 1 << 20), .failure(.resourceLimit))
        for id in ids { XCTAssertNoThrow(try answer(gate, render(id)).get()) }
        XCTAssertEqual(try answer(gate, render(ids[0], side: 2048)), .failure(.resourceLimit))
        XCTAssertNoThrow(try answer(gate, render(ids[0])).get())
        for id in ids.dropFirst() { XCTAssertNoThrow(try answer(gate, .close(id: id)).get()) }
        XCTAssertNoThrow(try answer(gate, render(ids[0], side: 2048)).get())
        XCTAssertNoThrow(try open(gate, spaces: 1 << 20).get())
        XCTAssertEqual(try answer(gate, render(ids[1])), .failure(.malformedInput))
    }

    func testALargeFileDrawsAndTakesNewColorsAlone() throws {
        let gate = LottieMemoryGate(limit: 100 << 20), id = try open(gate, spaces: 7 << 20).get(), local = try XCTUnwrap(PortableLottieAnimation(json: Self.json))
        for red in [nil, 0.25, 1] {
            let colors = red.flatMap { LottieColorValue(keyPath: "**", red: $0, green: 0, blue: 0) }.map { [$0] } ?? []
            colors.forEach(local.setColor)
            XCTAssertEqual(try pixels(gate, render(id, side: 512, colors: colors)), local.renderedFrame(5, width: 512, height: 512, bytesPerRow: 2048))
        }
        XCTAssertEqual(try answer(gate, render(id, side: 4000)), .failure(.unsupportedInput))
        XCTAssertNoThrow(try answer(gate, render(id)).get())
    }

    func testParallelOpeningsKeepTheFileLimitAndReturnTheirBytes() throws {
        let gate = LottieMemoryGate(files: 4 << 20), lock = NSLock(), size = Self.json.utf8.count + 1 << 20
        var ids: [Int64] = [], refusals: [IsolatedFailureCode] = []
        DispatchQueue.concurrentPerform(iterations: 32) { index in
            let result = index % 4 == 0 ? try? answer(gate, .open(input: Data(repeating: 32, count: 1 << 20), options: JSONEncoder().encode(LottieRenderOptions()))).map { _ in Int64(0) }
                : try? open(gate, spaces: 1 << 20)
            lock.withLock {
                switch result {
                case let .success(id)?: ids.append(id)
                case let .failure(code)?: refusals.append(code)
                case nil: XCTFail("open")
                }
            }
        }
        while case let .success(id) = try open(gate, spaces: 1 << 20) { ids.append(id) }
        XCTAssertEqual(ids.count, 3)
        XCTAssertTrue(refusals.allSatisfy { [.resourceLimit, .malformedInput].contains($0) })
        XCTAssertEqual(gate.usage.files, 3 * size)
        for id in ids { XCTAssertNoThrow(try answer(gate, .close(id: id)).get()) }
        XCTAssertEqual([gate.usage.live, gate.usage.files, gate.usage.used], [0, 0, 0])
    }

    func testAFileThatGrowsWithItsColorsKeepsTheFileLimit() throws {
        let limit = 8 << 20, gate = LottieMemoryGate(files: limit), ids = try (0 ..< 3).map { _ in try open(gate, spaces: 2 << 20).get() }, before = gate.usage.files
        let input = Data((String(Self.json.dropLast()) + #","x":["# + Array(repeating: #"{"k":[0,0,0,1]}"#, count: 60_000).joined(separator: ",") + "]}").utf8)
        XCTAssertLessThan(before + input.count, limit)
        let growing = LottiePayload.open(input: input, options: try JSONEncoder().encode(LottieRenderOptions(color: [1.0 / 3, 1.0 / 3, 1.0 / 3])))
        XCTAssertEqual(try answer(gate, growing), .failure(.resourceLimit))
        XCTAssertEqual(gate.usage.files, before)
        for id in ids { XCTAssertNoThrow(try answer(gate, render(id)).get()) }
        for id in ids.dropFirst() { XCTAssertNoThrow(try answer(gate, .close(id: id)).get()) }
        let grown = try XCTUnwrap(LottieOpenReply(answer(gate, growing).get())).id
        XCTAssertGreaterThan(gate.usage.files, before / 3 + 3 * input.count)
        XCTAssertLessThanOrEqual(gate.usage.files, limit)
        for id in [ids[0], grown] { XCTAssertNoThrow(try answer(gate, render(id)).get()) }
        for id in [ids[0], grown] { XCTAssertNoThrow(try answer(gate, .close(id: id)).get()) }
        XCTAssertEqual([gate.usage.live, gate.usage.files, gate.usage.used], [0, 0, 0])
    }

    func testACancelledRequestStopsWaiting() throws {
        let gate = LottieMemoryGate(limit: 116 << 20), ids = try (0 ..< 2).map { _ in try open(gate).get() }
        let isDrawing = DispatchSemaphore(value: 0), mayEnd = DispatchSemaphore(value: 0), ended = expectation(description: "ended")
        var frames = 0
        Thread.detachNewThread {
            let result = try? self.answer(gate, self.render(ids[0], count: 2, side: 256)) {
                frames += 1
                if frames == 2 {
                    isDrawing.signal()
                    mayEnd.wait()
                }
                return false
            }
            XCTAssertNotNil(try? result?.get())
            ended.fulfill()
        }
        XCTAssertEqual(isDrawing.wait(timeout: .now() + 10), .success)
        let start = Date()
        XCTAssertEqual(try answer(gate, render(ids[1], side: 2048)) { Date().timeIntervalSince(start) > 0.1 }, .failure(.cancelled))
        mayEnd.signal()
        wait(for: [ended], timeout: 10)
        XCTAssertNoThrow(try answer(gate, render(ids[1], side: 2048)).get())
    }

    func testALargeFrameGetsThroughWhileSmallOnesKeepComing() throws {
        let gate = LottieMemoryGate(limit: 120 << 20), ids = try (0 ..< 9).map { _ in try open(gate).get() }, group = DispatchGroup(), lock = NSLock()
        var isDone = false
        for id in ids.dropFirst() {
            group.enter()
            Thread.detachNewThread {
                while !lock.withLock({ isDone }) {
                    XCTAssertNotNil(try? self.answer(gate, self.render(id, side: 512)).get())
                }
                group.leave()
            }
        }
        var slowest = 0.0
        for _ in 0 ..< 10 {
            let start = Date()
            XCTAssertNoThrow(try answer(gate, render(ids[0], side: 2048)).get())
            slowest = max(slowest, Date().timeIntervalSince(start))
        }
        lock.withLock { isDone = true }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success)
        XCTAssertLessThan(slowest, LottieRenderLimits.renderWatchdog / 2)
    }

    private func gzip(_ json: String, repeatingLastByte runs: Int) -> Data {
        let head = Array(json.utf8), size = head.count + runs * 258
        var bits: UInt32 = 0b011, used: UInt32 = 3, packed: [UInt8] = [], crc: UInt32 = .max
        func put(_ code: String) {
            for bit in code {
                bits |= (bit == "1" ? 1 : 0) << used
                used += 1
                if used == 8 { packed.append(UInt8(bits)); bits = 0; used = 0 }
            }
        }
        for _ in 0 ..< runs { put("1100010100000") }
        put("000000000000000")
        for index in 0 ..< size {
            crc ^= UInt32(index < head.count ? head[index] : head[head.count - 1])
            for _ in 0 ..< 8 { crc = crc >> 1 ^ (crc & 1 == 1 ? 0xedb8_8320 : 0) }
        }
        let count = UInt16(head.count), fields = [~crc, UInt32(size)].flatMap { value in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) } }
        let start: [UInt8] = [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 0], lengths: [UInt8] = [count, ~count].flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        return Data([start, lengths, Array(head), packed, fields].joined())
    }

    func testAPackedFileIsMeasuredUnpacked() throws {
        let gate = LottieMemoryGate(limit: 100 << 20), options = try JSONEncoder().encode(LottieRenderOptions(maximumOutputSize: 16 << 20))
        let small = gzip(Self.json + " ", repeatingLastByte: 100), large = gzip(Self.json + " ", repeatingLastByte: 40_000)
        XCTAssertLessThan(large.count, 100_000)
        XCTAssertNoThrow(try answer(gate, .open(input: small, options: options)).get())
        XCTAssertEqual(try answer(gate, .open(input: large, options: options)), .failure(.unsupportedInput))
        XCTAssertNoThrow(try answer(LottieMemoryGate(), .open(input: large, options: options)).get())
        XCTAssertNoThrow(try answer(gate, .open(input: small, options: options)).get())
    }

    func testLargeFramesWaitForEachOther() throws {
        let gate = LottieMemoryGate(limit: 120 << 20), ids = try (0 ..< 8).map { _ in try open(gate).get() }, group = DispatchGroup()
        let expected = try pixels(gate, render(ids[0], side: 2048))
        let small = try pixels(gate, render(ids[0], side: 1024))
        for id in ids {
            group.enter()
            Thread.detachNewThread {
                let frames = (0 ..< 10).flatMap { _ in [try? self.pixels(gate, self.render(id, side: 1024)), try? self.pixels(gate, self.render(id, side: 2048))] }
                for (index, frame) in frames.enumerated() { XCTAssertTrue(frame == (index % 2 == 0 ? small : expected), "\(index)") }
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
        XCTAssertLessThan(gate.usage.live, ids.count)
    }

    func testTheFileIsReadOnceForAllColors() throws {
        var shapes = (0 ..< 40).map { #"{"ty":"fl","nm":"Fill \#($0)","c":{"a":0,"k":[0,0,0,1]},"o":{"a":0,"k":100}}"# }.joined(separator: ",")
        for depth in 0 ..< 60 { shapes = #"{"ty":"gr","nm":"Group \#(depth)","it":[\#(shapes)]}"# }
        let layers = (0 ..< 20).map { #"{"ty":4,"nm":"Layer \#($0)","ks":{},"shapes":[\#(shapes)]}"# }.joined(separator: ",")
        let json = Array(#"{"v":"5","layers":[\#(layers)]}"#.utf8), nodes = 20 * (1 + 60 + 40)
        let colors = try (0 ..< LottieRenderLimits.maximumColors).map { try XCTUnwrap(LottieColorValue(keyPath: "**.Fill \($0)", red: 0, green: 0, blue: 1)) }
        var one = LottieKeyPathColors(json), all = LottieKeyPathColors(json)
        let reads = one.reads
        _ = one.apply([colors[0]])
        let painted = all.apply(colors)
        XCTAssertLessThan(reads, 6 * nodes)
        XCTAssertEqual([one.reads, all.reads], [reads, reads])
        XCTAssertEqual([one.visits, all.visits], [nodes, nodes * colors.count])
        XCTAssertEqual(String(decoding: painted, as: UTF8.self).components(separatedBy: #""k":[0.0,0.0,1.0,1]"#).count - 1, 20 * 40)
    }
}
