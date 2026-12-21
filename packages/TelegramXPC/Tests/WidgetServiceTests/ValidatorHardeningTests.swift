import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
@testable import WidgetEngineXPC
@testable import WidgetEngineServer
@testable import WidgetServiceServer

final class ValidatorHardeningTests: XCTestCase {
    private var rig: WidgetServiceTestRig!
    override func setUp() { rig = WidgetServiceTestRig(installFactories: false) }
    override func tearDown() { rig.tearDown() }

    private static let skeleton = "[{\"op\":\"el\",\"id\":2,\"tag\":\"html\"},{\"op\":\"ins\",\"parent\":1,\"id\":2,\"before\":null},{\"op\":\"el\",\"id\":3,\"tag\":\"body\"},{\"op\":\"ins\",\"parent\":2,\"id\":3,\"before\":null}]"
    private static let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

    private static func iconNames(_ count: Int) -> [String] {
        let regular = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/twidget/apple/Sources/TwidgetAssets/icons/regular").standardized
        return Array(((try? FileManager.default.contentsOfDirectory(atPath: regular.path)) ?? []).filter { $0.hasSuffix(".svg") }.map { String($0.dropLast(4)) }.sorted().prefix(count))
    }

    private static func fillRect(_ size: Double, name: String = "fillRect") -> WidgetCanvasBatch {
        WidgetCanvasBatch(words: [0, 0, 0, 4, 0, 0, 0, 0, 0, size, 0, size], strings: [name])
    }

    private func failure(_ result: Result<TrustedValidator.RenderBatch, RemoteWidgetValidator.ReplyViolation>) -> String? {
        if case .failure(let v) = result { return v.reason }; return nil
    }

    private func validate(icons names: [String], resolveIcons: Bool = true) -> (out: String, elapsed: TimeInterval, alive: Bool) {
        let remote = RemoteWidgetValidator(endpoint: rig.endpoint, theme: "light", shared: false) { _, _ in }
        remote.setAssetResolver(resolveIcons ? { _ in XCTFail("the app was asked for an icon"); return nil } : nil)
        let images = names.enumerated().map { "{\"op\":\"el\",\"id\":\($0 + 10),\"tag\":\"img\",\"attrs\":{\"src\":\"icon:\($1)\"}},{\"op\":\"ins\",\"parent\":3,\"id\":\($0 + 10),\"before\":null}" }.joined(separator: ",")
        var out = "", elapsed: TimeInterval = 0
        let done = expectation(description: "validated")
        remote.perform {
            _ = remote.processOpsForRenderer(Self.skeleton, canvas: [:], typed: false)
            let s = Date()
            if case .json(let json) = remote.processOpsForRenderer("[\(images)]", canvas: [:], typed: false) { out = json }
            elapsed = Date().timeIntervalSince(s); done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return (out, elapsed, remote.isAlive)
    }

    func testIconResolutionInsideServiceAndOptOutPlaceholder() {
        let names = Self.iconNames(200); XCTAssertEqual(names.count, 200)
        let lock = NSLock(); var asked = Set<String>(); let saved = WidgetValidatorSession.iconResolver
        WidgetValidatorSession.iconResolver = { name in
            lock.lock(); asked.insert(name); lock.unlock()
            return WidgetValidatorSession.defaultIconResolver(name) != nil ? Self.png : nil
        }
        let custom = validate(icons: names); WidgetValidatorSession.iconResolver = saved
        XCTAssertTrue(custom.alive && custom.elapsed < 2); XCTAssertEqual(asked.count, names.count)
        XCTAssertFalse(custom.out.contains("icon:") || custom.out.contains("data-tg-placeholder"))
        XCTAssertEqual(custom.out.components(separatedBy: "data:image/png").count - 1, names.count)

        let bundled = validate(icons: names)
        XCTAssertTrue(bundled.alive && bundled.elapsed < 2)
        XCTAssertFalse(bundled.out.contains("icon:") || bundled.out.contains("data-tg-placeholder"))
        XCTAssertEqual(bundled.out.components(separatedBy: "data:image/png").count - 1, names.count)
        XCTAssertTrue(validate(icons: ["airplane"], resolveIcons: false).out.contains("data-tg-placeholder"))
    }

    func testReplyShapeLimitsAndOversizeFailClosed() {
        for text in ["{\"op\":\"el\"}", "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}] junk", "x", "[1,2]", "[\"a\"]", "[{\"op\":\"el\"},", "\"[]\""] {
            for typed in [false, true] { XCTAssertNotNil(failure(RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: text), canvas: [:], placeholders: nil, typed: typed, strict: false)), text) }
        }
        let valid = "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}]"
        if case .success(.json(let json)) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: valid), canvas: [:], placeholders: nil, typed: false, strict: false) { XCTAssertEqual(json, valid) } else { XCTFail() }
        if case .success(.ops(let ops)) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: valid), canvas: [:], placeholders: nil, typed: true, strict: false) { XCTAssertEqual(ops.count, 1) } else { XCTFail() }
        if case .success(.empty) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: "[]"), canvas: [:], placeholders: nil, typed: true, strict: false) {} else { XCTFail() }

        XCTAssertTrue(RemoteWidgetValidator.stringArray("[\"click\",\"pointerdown\"]"))
        XCTAssertFalse(RemoteWidgetValidator.stringArray("[\"click\"],\"x\":[1]") || RemoteWidgetValidator.stringArray("[{\"a\":1}]"))
        XCTAssertFalse(RemoteWidgetValidator.stringArray("[" + Array(repeating: "\"a\"", count: WidgetValidatorXPCInterface.maxListEntries + 1).joined(separator: ",") + "]"))
        XCTAssertTrue(RemoteWidgetValidator.opsArray("[{\"op\":\"stylesheet\",\"id\":1,\"css\":\"a{}\"}]"))
        XCTAssertFalse(RemoteWidgetValidator.opsArray("[{\"op\":\"x\"}]}],\"evil\":{"))
        XCTAssertTrue(RemoteWidgetValidator.object("{\"q\":\"rect\",\"id\":2}"))
        XCTAssertFalse(RemoteWidgetValidator.object("{\"q\":\"rect\"},\"qid\":9") || RemoteWidgetValidator.object("[1]"))

        let oversize = "[" + Array(repeating: "{\"op\":\"rm\",\"id\":2}", count: WidgetValidatorXPCInterface.maxOpsPerBatch + 1).joined(separator: ",") + "]"
        XCTAssertNotNil(failure(RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: oversize), canvas: [:], placeholders: nil, typed: false, strict: false)))
        XCTAssertFalse(RemoteWidgetValidator.opsArray(oversize))
    }

    func testCanvasIdsEnvelopeAndRoundTripKeys() {
        let canvas: [Int: WidgetCanvasBatch] = [0: Self.fillRect(1), 1: Self.fillRect(2), 2: Self.fillRect(3)]
        let placeholders = [(id: 7, key: 0), (id: 8, key: 1), (id: 9, key: 2)]
        func run(_ ids: [Int], _ keys: [Int], typed: Bool = true, text: String? = nil, sent: [Int: WidgetCanvasBatch] = canvas) -> Result<TrustedValidator.RenderBatch, RemoteWidgetValidator.ReplyViolation> {
            RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: text, canvasIds: ids, canvasKeys: keys), canvas: sent, placeholders: placeholders, typed: typed, strict: false)
        }
        if case .success(.ops(let ops)) = run([7, 8, 9], [0, 1, 2]) { XCTAssertEqual(ops.map(\.id), [7, 8, 9]) } else { XCTFail() }
        if case .success(.ops(let ops)) = run([7, 9], [0, 2]) { XCTAssertEqual(ops.map(\.id), [7, 9]) } else { XCTFail() }
        let bad: [([Int], [Int], Bool, String?, [Int: WidgetCanvasBatch])] = [
            ([7, 7], [0, 0], true, nil, canvas), ([8, 7], [1, 0], true, nil, canvas), ([7, 8, 9, 9], [0, 1, 2, 3], true, nil, canvas),
            ([7], [5], true, nil, canvas), ([9], [0], true, nil, canvas), ([7, 8], [0], true, nil, canvas), ([], [], true, nil, canvas),
            ([7], [0], false, nil, canvas), ([7], [0], true, "[]", canvas),
            ([7], [0], true, nil, [0: Self.fillRect(1, name: "url(icon:airplane)")]),
            ([7], [0], true, nil, [0: WidgetCanvasBatch(words: [0, 0, 0, 1, 4, 5], strings: ["drawImage"])]),
            ([7], [0], true, nil, [0: Self.fillRect(1, name: "evalScript")]),
        ]
        for (ids, keys, typed, text, sent) in bad { XCTAssertNotNil(failure(run(ids, keys, typed: typed, text: text, sent: sent))) }

        var kinds: [String] = [], batch: TrustedValidator.RenderBatch?
        let remote = RemoteWidgetValidator(endpoint: rig.endpoint, theme: "light", shared: false) { kind, _ in kinds.append(kind) }
        let done = expectation(description: "canvas")
        remote.perform {
            _ = remote.processOpsForRenderer(Self.skeleton, canvas: [:], typed: true)
            _ = remote.processOpsForRenderer("[{\"op\":\"el\",\"id\":12,\"tag\":\"canvas\"},{\"op\":\"ins\",\"parent\":3,\"id\":12,\"before\":null},{\"op\":\"el\",\"id\":13,\"tag\":\"canvas\"},{\"op\":\"ins\",\"parent\":3,\"id\":13,\"before\":null}]", canvas: [:], typed: true)
            batch = remote.processOpsForRenderer("[{\"op\":\"canvas\",\"id\":13,\"bin\":0},{\"op\":\"canvas\",\"id\":12,\"bin\":1}]", canvas: [0: Self.fillRect(4), 1: Self.fillRect(6)], typed: true)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertTrue(remote.isAlive, remote.stopped ?? ""); XCTAssertFalse(kinds.contains("protocol-violation"))
        guard case .ops(let ops) = batch else { return XCTFail("no canvas ops") }
        XCTAssertEqual(ops.map(\.id), [13, 12]); XCTAssertEqual(ops.map { $0.canvas?.words ?? [] }, [Self.fillRect(4).words, Self.fillRect(6).words])
    }

    func testReplyBudgetClampingAndForgedServiceRefusal() {
        XCTAssertFalse(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 8 << 20)), requestBytes: 1024))
        XCTAssertTrue(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 1 << 20)), requestBytes: 1024))
        XCTAssertTrue(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 12 << 20)), requestBytes: 4 << 20))
        XCTAssertEqual([RemoteWidgetValidator.clampedNodes(-5), RemoteWidgetValidator.clampedNodes(Int.max), RemoteWidgetValidator.clampedNodes(12)], [0, WidgetValidatorXPCInterface.maxNodes, 12])
        XCTAssertNil(RemoteWidgetValidator.clampedCpuMs(.nan, elapsedMs: 5))
        XCTAssertNil(RemoteWidgetValidator.clampedCpuMs(-1, elapsedMs: 5))
        XCTAssertNil(RemoteWidgetValidator.clampedCpuMs(.infinity, elapsedMs: 5))
        XCTAssertEqual(RemoteWidgetValidator.clampedCpuMs(1e9, elapsedMs: 5), 5)
        XCTAssertEqual(RemoteWidgetValidator.clampedCpuMs(2, elapsedMs: 5), 2)

        let forger = StubValidatorService(reply: WidgetValidatorReply(text: "[{\"op\":\"el\"}]],\"x\":[", nodes: Int.max, cpuMs: 1e12))
        defer { forger.invalidate() }
        var kinds: [String] = [], charged: Double = 0, batch: TrustedValidator.RenderBatch?, nodes = 0
        let remote = RemoteWidgetValidator(endpoint: forger.endpoint, theme: "light", shared: false) { kind, _ in kinds.append(kind) }
        remote.setCpuSink { charged += $0 }
        let done = expectation(description: "forged")
        remote.perform { batch = remote.processOpsForRenderer("[]", canvas: [:], typed: false); nodes = remote.nodeCount; done.fulfill() }
        wait(for: [done], timeout: 10)
        if case .empty = batch {} else { XCTFail("forged ops reached the renderer") }
        XCTAssertEqual(nodes, WidgetValidatorXPCInterface.maxNodes); XCTAssertLessThan(charged, 10_000)
        XCTAssertFalse(remote.isAlive); XCTAssertNotNil(remote.stopped); XCTAssertTrue(kinds.contains("protocol-violation"))
    }
}
