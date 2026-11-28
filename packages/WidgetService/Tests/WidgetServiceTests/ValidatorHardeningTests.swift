import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import WidgetServiceServer

final class ValidatorHardeningTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: WidgetService!

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUp() {
        let engines = WidgetEngineService(resources: .shared)
        engines.requiresSandbox = false
        engines.requiredBackend = .nova
        let renders = WidgetRenderService()
        renders.requiresSandbox = false
        service = WidgetService(engines: engines, renders: renders)
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
    }

    override func tearDown() {
        service.invalidateAll()
        listener.invalidate()
    }

    private static let skeleton = "[{\"op\":\"el\",\"id\":2,\"tag\":\"html\"},{\"op\":\"ins\",\"parent\":1,\"id\":2,\"before\":null},{\"op\":\"el\",\"id\":3,\"tag\":\"body\"},{\"op\":\"ins\",\"parent\":2,\"id\":3,\"before\":null}]"

    private static func iconNames(_ count: Int) -> [String] {
        let regular = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/twidget/apple/Sources/TwidgetAssets/icons/regular").standardized
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: regular.path)) ?? []).filter { $0.hasSuffix(".svg") }.map { String($0.dropLast(4)) }.sorted()
        return Array(names.prefix(count))
    }

    private static let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

    private final class Asked {
        let lock = NSLock()
        var names = Set<String>()
    }

    private func validate(icons names: [String]) -> (out: String, elapsed: TimeInterval, alive: Bool) {
        let remote = RemoteWidgetValidator(endpoint: listener.endpoint, theme: "light", shared: false) { _, _ in }
        remote.setAssetResolver { _ in XCTFail("the app was asked for an icon"); return nil }
        let images = names.enumerated().map { index, name in
            "{\"op\":\"el\",\"id\":\(index + 10),\"tag\":\"img\",\"attrs\":{\"src\":\"icon:\(name)\"}},{\"op\":\"ins\",\"parent\":3,\"id\":\(index + 10),\"before\":null}"
        }.joined(separator: ",")
        var out = ""
        var elapsed: TimeInterval = 0
        let done = expectation(description: "validated")
        remote.perform {
            _ = remote.processOpsForRenderer(Self.skeleton, canvas: [:], typed: false)
            let started = Date()
            if case .json(let json) = remote.processOpsForRenderer("[\(images)]", canvas: [:], typed: false) {
                out = json
            }
            elapsed = Date().timeIntervalSince(started)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return (out, elapsed, remote.isAlive)
    }

    func testManyDistinctIconsResolveInsideTheServiceWithoutWaitingOnTheApp() throws {
        let names = Self.iconNames(200)
        XCTAssertEqual(names.count, 200)
        let asked = Asked()
        let saved = WidgetValidatorSession.iconResolver
        WidgetValidatorSession.iconResolver = { name in
            asked.lock.lock()
            asked.names.insert(name)
            asked.lock.unlock()
            return TwidgetIconsProbe.known(name) ? Self.png : nil
        }
        defer { WidgetValidatorSession.iconResolver = saved }
        let result = validate(icons: names)
        XCTAssertTrue(result.alive)
        XCTAssertLessThan(result.elapsed, 2, "200 icons took \(result.elapsed) s")
        XCTAssertEqual(asked.names.count, names.count)
        XCTAssertFalse(result.out.contains("icon:"), String(result.out.prefix(400)))
        XCTAssertFalse(result.out.contains("data-tg-placeholder"), String(result.out.prefix(400)))
        XCTAssertEqual(result.out.components(separatedBy: "data:image/png").count - 1, names.count)
    }

    func testTheBundledIconResolverAnswersInsideTheServiceQuickly() throws {
        let names = Self.iconNames(200)
        let result = validate(icons: names)
        XCTAssertTrue(result.alive)
        XCTAssertLessThan(result.elapsed, 2, "200 icons took \(result.elapsed) s")
        XCTAssertFalse(result.out.contains("icon:"))
        XCTAssertFalse(result.out.contains("data-tg-placeholder"), String(result.out.prefix(400)))
        XCTAssertEqual(result.out.components(separatedBy: "data:image/png").count - 1, names.count, "every bundled icon reaches the renderer as a PNG")
    }

    func testIconsStayUnresolvedWhenTheHostAsksForNone() throws {
        let remote = RemoteWidgetValidator(endpoint: listener.endpoint, theme: "light", shared: false) { _, _ in }
        remote.setAssetResolver(nil)
        var out = ""
        let done = expectation(description: "validated")
        remote.perform {
            _ = remote.processOpsForRenderer(Self.skeleton, canvas: [:], typed: false)
            if case .json(let json) = remote.processOpsForRenderer("[{\"op\":\"el\",\"id\":10,\"tag\":\"img\",\"attrs\":{\"src\":\"icon:airplane\"}},{\"op\":\"ins\",\"parent\":3,\"id\":10,\"before\":null}]", canvas: [:], typed: false) {
                out = json
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertTrue(out.contains("data-tg-placeholder"), out)
    }

    private static func fillRect(_ size: Double, name: String = "fillRect") -> WidgetCanvasBatch {
        return WidgetCanvasBatch(words: [0, 0, 0, 4, 0, 0, 0, 0, 0, size, 0, size], strings: [name])
    }

    private func failure(_ result: Result<TrustedValidator.RenderBatch, RemoteWidgetValidator.ReplyViolation>) -> String? {
        if case .failure(let violation) = result {
            return violation.reason
        }
        return nil
    }

    func testOpsThatAreNotAJSONArrayOfObjectsFailClosed() {
        for text in ["{\"op\":\"el\"}", "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}] junk", "x", "[1,2]", "[\"a\"]", "[{\"op\":\"el\"},", "\"[]\""] {
            for typed in [false, true] {
                XCTAssertNotNil(failure(RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: text), canvas: [:], placeholders: nil, typed: typed, strict: false)), text)
            }
        }
        if case .success(.json(let json)) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}]"), canvas: [:], placeholders: nil, typed: false, strict: false) {
            XCTAssertEqual(json, "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}]")
        } else {
            XCTFail("a valid batch was refused")
        }
        if case .success(.ops(let ops)) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: "[{\"op\":\"el\",\"id\":2,\"tag\":\"div\"}]"), canvas: [:], placeholders: nil, typed: true, strict: false) {
            XCTAssertEqual(ops.count, 1)
        } else {
            XCTFail("a valid typed batch was refused")
        }
        if case .success(.empty) = RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: "[]"), canvas: [:], placeholders: nil, typed: true, strict: false) {} else {
            XCTFail("an empty batch is empty")
        }
    }

    func testOtherAnswersMustHaveTheirShape() {
        XCTAssertTrue(RemoteWidgetValidator.stringArray("[\"click\",\"pointerdown\"]"))
        XCTAssertFalse(RemoteWidgetValidator.stringArray("[\"click\"],\"x\":[1]"))
        XCTAssertFalse(RemoteWidgetValidator.stringArray("[{\"a\":1}]"))
        XCTAssertFalse(RemoteWidgetValidator.stringArray("[" + Array(repeating: "\"a\"", count: WidgetValidatorXPCInterface.maxListEntries + 1).joined(separator: ",") + "]"))
        XCTAssertTrue(RemoteWidgetValidator.opsArray("[{\"op\":\"stylesheet\",\"id\":1,\"css\":\"a{}\"}]"))
        XCTAssertFalse(RemoteWidgetValidator.opsArray("[{\"op\":\"x\"}]}],\"evil\":{"))
        XCTAssertTrue(RemoteWidgetValidator.object("{\"q\":\"rect\",\"id\":2}"))
        XCTAssertFalse(RemoteWidgetValidator.object("{\"q\":\"rect\"},\"qid\":9"))
        XCTAssertFalse(RemoteWidgetValidator.object("[1]"))
    }

    func testAnOversizeBatchFailsClosed() {
        let one = "{\"op\":\"rm\",\"id\":2}"
        let text = "[" + Array(repeating: one, count: WidgetValidatorXPCInterface.maxOpsPerBatch + 1).joined(separator: ",") + "]"
        XCTAssertNotNil(failure(RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: text), canvas: [:], placeholders: nil, typed: false, strict: false)))
        XCTAssertFalse(RemoteWidgetValidator.opsArray(text))
    }

    func testCanvasIdsMustBeUniqueInOrderAndNoMoreThanWereSent() {
        let canvas: [Int: WidgetCanvasBatch] = [0: Self.fillRect(1), 1: Self.fillRect(2), 2: Self.fillRect(3)]
        let placeholders = [(id: 7, key: 0), (id: 8, key: 1), (id: 9, key: 2)]
        func run(_ ids: [Int], _ keys: [Int], typed: Bool = true, text: String? = nil, places: [(id: Int, key: Int)]? = placeholders, sent: [Int: WidgetCanvasBatch] = canvas) -> Result<TrustedValidator.RenderBatch, RemoteWidgetValidator.ReplyViolation> {
            return RemoteWidgetValidator.renderBatch(WidgetValidatorReply(text: text, canvasIds: ids, canvasKeys: keys), canvas: sent, placeholders: places, typed: typed, strict: false)
        }
        if case .success(.ops(let ops)) = run([7, 8, 9], [0, 1, 2]) {
            XCTAssertEqual(ops.map { $0.id }, [7, 8, 9])
        } else {
            XCTFail("the batches the app sent were refused")
        }
        if case .success(.ops(let ops)) = run([7, 9], [0, 2]) {
            XCTAssertEqual(ops.map { $0.id }, [7, 9])
        } else {
            XCTFail("a dropped batch is allowed")
        }
        XCTAssertNotNil(failure(run([7, 7], [0, 0])), "twice")
        XCTAssertNotNil(failure(run([8, 7], [1, 0])), "out of order")
        XCTAssertNotNil(failure(run([7, 8, 9, 9], [0, 1, 2, 3])), "more than sent")
        XCTAssertNotNil(failure(run([7], [5])), "a batch never sent")
        XCTAssertNotNil(failure(run([9], [0])), "another element")
        XCTAssertNotNil(failure(run([7, 8], [0])), "ids without keys")
        XCTAssertNotNil(failure(run([], [])), "nothing")
        XCTAssertNotNil(failure(run([7], [0], typed: false)), "a JSON renderer")
        XCTAssertNotNil(failure(run([7], [0], text: "[]")), "both")
        XCTAssertNotNil(failure(run([7], [0], sent: [0: Self.fillRect(1, name: "url(icon:airplane)")])), "outside the envelope")
        XCTAssertNotNil(failure(run([7], [0], sent: [0: WidgetCanvasBatch(words: [0, 0, 0, 1, 4, 5], strings: ["drawImage"])])), "an element as an argument")
        XCTAssertNotNil(failure(run([7], [0], sent: [0: Self.fillRect(1, name: "evalScript")])), "an unknown call")
    }

    func testCanvasBatchesComeBackAsTheKeysTheAppSent() throws {
        var kinds: [String] = []
        let remote = RemoteWidgetValidator(endpoint: listener.endpoint, theme: "light", shared: false) { kind, _ in kinds.append(kind) }
        var batches: [TrustedValidator.RenderBatch] = []
        let done = expectation(description: "validated")
        remote.perform {
            _ = remote.processOpsForRenderer(Self.skeleton, canvas: [:], typed: true)
            _ = remote.processOpsForRenderer("[{\"op\":\"el\",\"id\":12,\"tag\":\"canvas\"},{\"op\":\"ins\",\"parent\":3,\"id\":12,\"before\":null},{\"op\":\"el\",\"id\":13,\"tag\":\"canvas\"},{\"op\":\"ins\",\"parent\":3,\"id\":13,\"before\":null}]", canvas: [:], typed: true)
            batches.append(remote.processOpsForRenderer("[{\"op\":\"canvas\",\"id\":13,\"bin\":0},{\"op\":\"canvas\",\"id\":12,\"bin\":1}]", canvas: [0: Self.fillRect(4), 1: Self.fillRect(6)], typed: true))
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertTrue(remote.isAlive, remote.stopped ?? "")
        XCTAssertFalse(kinds.contains("protocol-violation"))
        guard case .ops(let ops) = batches.first else {
            return XCTFail("no canvas ops")
        }
        XCTAssertEqual(ops.map { $0.id }, [13, 12])
        XCTAssertEqual(ops.map { $0.canvas?.words ?? [] }, [Self.fillRect(4).words, Self.fillRect(6).words])
    }

    func testAReplyIsCappedByItsRequest() {
        XCTAssertFalse(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 8 << 20)), requestBytes: 1024), "an 8 MB answer to a 1 KB batch")
        XCTAssertTrue(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 1 << 20)), requestBytes: 1024), "icon expansion fits the slack")
        XCTAssertTrue(RemoteWidgetValidator.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: 12 << 20)), requestBytes: 4 << 20))
    }

    func testServiceReportedCountersAreClamped() {
        XCTAssertEqual(RemoteWidgetValidator.clampedNodes(-5), 0)
        XCTAssertEqual(RemoteWidgetValidator.clampedNodes(Int.max), WidgetValidatorXPCInterface.maxNodes)
        XCTAssertEqual(RemoteWidgetValidator.clampedNodes(12), 12)
        XCTAssertNil(RemoteWidgetValidator.clampedCpuMs(.nan, elapsedMs: 5))
        XCTAssertNil(RemoteWidgetValidator.clampedCpuMs(-1, elapsedMs: 5))
        XCTAssertEqual(RemoteWidgetValidator.clampedCpuMs(.infinity, elapsedMs: 5), nil)
        XCTAssertEqual(RemoteWidgetValidator.clampedCpuMs(1e9, elapsedMs: 5), 5)
        XCTAssertEqual(RemoteWidgetValidator.clampedCpuMs(2, elapsedMs: 5), 2)
    }

    private final class Forger: NSObject, NSXPCListenerDelegate, WidgetValidatorServiceXPC {
        var reply = WidgetValidatorReply()
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = WidgetValidatorXPCInterface.service()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void) { reply(nil) }
        func validatorSend(_ request: Data) {}
        func validatorCall(_ request: Data, reply: @escaping (Data) -> Void) { reply(WidgetValidatorXPCInterface.encode(self.reply)) }
    }

    func testAForgedServiceStopsTheWidgetInsteadOfReachingTheRenderer() {
        let forger = Forger()
        let forged = NSXPCListener.anonymous()
        forged.delegate = forger
        forged.resume()
        defer { forged.invalidate() }
        forger.reply = WidgetValidatorReply(text: "[{\"op\":\"el\"}]],\"x\":[", nodes: Int.max, cpuMs: 1e12)
        var kinds: [String] = []
        let remote = RemoteWidgetValidator(endpoint: forged.endpoint, theme: "light", shared: false) { kind, _ in kinds.append(kind) }
        var charged: Double = 0
        remote.setCpuSink { charged += $0 }
        var batch: TrustedValidator.RenderBatch?
        var nodes = 0
        let done = expectation(description: "answered")
        remote.perform {
            batch = remote.processOpsForRenderer("[]", canvas: [:], typed: false)
            nodes = remote.nodeCount
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        if case .empty = batch {} else { XCTFail("forged ops reached the renderer") }
        XCTAssertEqual(nodes, WidgetValidatorXPCInterface.maxNodes)
        XCTAssertLessThan(charged, 10_000)
        XCTAssertFalse(remote.isAlive)
        XCTAssertNotNil(remote.stopped)
        XCTAssertTrue(kinds.contains("protocol-violation"))
    }
}

private enum TwidgetIconsProbe {
    static func known(_ name: String) -> Bool {
        return WidgetValidatorSession.defaultIconResolver(name) != nil
    }
}
