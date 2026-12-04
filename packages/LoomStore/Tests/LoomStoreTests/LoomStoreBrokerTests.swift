import Foundation
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomStore

private final class ListenerHost: NSObject, NSXPCListenerDelegate {
    let broker: LoomStoreBroker
    let namespace: LoomStoreNamespace
    var sessions: [LoomStoreBrokerSession] = []

    init(broker: LoomStoreBroker, namespace: LoomStoreNamespace) {
        self.broker = broker
        self.namespace = namespace
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        sessions.append(broker.export(connection, namespace: namespace))
        connection.resume()
        return true
    }
}

final class LoomStoreBrokerTests: XCTestCase {
    private let widget = LoomStoreNamespace.widget(id: "notes", publisher: .signer("alice"))
    private let victim = LoomStoreNamespace.app(screen: "settings.privacy")

    private func call(_ session: LoomStoreBrokerSession, _ request: Data) -> Value? {
        var reply: Data?
        session.handle(request) { reply = $0 }
        spin(2) { reply != nil }
        return reply.flatMap(LoomStoreWire.decode)
    }

    func testRealXPCConnectionIsBoundToItsNamespace() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        loaded(store, victim)
        store.apply(victim, [.set("pin", .string("1234"))])
        let host = ListenerHost(broker: LoomStoreBroker(store: store), namespace: widget)
        let listener = NSXPCListener.anonymous()
        listener.delegate = host
        listener.resume()
        defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = LoomStoreWire.interface()
        connection.resume()
        defer { connection.invalidate() }
        guard let proxy = connection.remoteObjectProxy as? LoomStoreXPC else { return XCTFail("no proxy") }
        let remote = LoomStoreRemote(proxy: proxy)
        remote.batchDelay = 0.01
        var ready = false
        remote.prepare { ready = true }
        spin(3) { ready }
        XCTAssertTrue(ready)
        XCTAssertNil(remote.get("pin"))
        remote.apply([.set("note", .string("hello"))]) { _, _ in XCTFail() }
        spin(3) { store.get(widget, "note") != nil }
        XCTAssertEqual(store.get(widget, "note"), .string("hello"))
        XCTAssertEqual(store.get(victim, "pin"), .string("1234"))
        XCTAssertEqual(store.keys(victim), ["pin"])
        XCTAssertEqual(host.sessions.map { $0.namespace }, [widget])
    }

    func testRequestsCarryNoIdentity() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        loaded(store, victim)
        store.apply(victim, [.set("pin", .string("1234"))])
        let session = LoomStoreBroker(store: store).session(widget)
        let forged = LoomStoreWire.encode(.list([.string("load"), .string(victim.id.base64EncodedString())]))!
        XCTAssertEqual(call(session, forged), .list([.string("error"), .string("protocol"), .null]))
        guard case let .list(parts)? = call(session, LoomStoreWire.load()) else { return XCTFail() }
        XCTAssertEqual(parts.last, .list([]))
    }

    func testMalformedRequestsAreRefusedAndCloseTheSession() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        var closed = 0
        let session = LoomStoreBroker(store: store).session(widget) { closed += 1 }
        let bad: [Data] = [
            Data(),
            Data([0xff]),
            LoomStoreCodec.encode(.string("load"))!,
            LoomStoreWire.encode(.list([.string("apply"), .list([])]))!,
            LoomStoreWire.encode(.list([.string("apply"), .list([.list([.string("set"), .int(1), .int(2)])])]))!,
            LoomStoreWire.encode(.list([.string("apply"), .list([.list([.string("drop"), .string("k")])])]))!,
            LoomStoreWire.encode(.list([.string("apply"), .list(Array(repeating: .list([.string("clear")]), count: 257))]))!,
            Data(count: 3 << 20),
        ]
        for request in bad {
            XCTAssertEqual(call(session, request), .list([.string("error"), .string("protocol"), .null]))
        }
        XCTAssertEqual(closed, 1, "the eighth protocol error ends the session")
        XCTAssertEqual(call(session, LoomStoreWire.load()), .list([.string("error"), .string("unavailable"), .null]))
    }

    func testBrokerEnforcesQuotaAndRate() {
        var c = LoomStoreConfiguration(limits: [.widget: LoomStoreLimits(maxBytes: 100, opsBurst: 10_000)])
        c.xpcRequestsBurst = 5
        c.xpcRequestsPerSecond = 0.001
        let store = LoomStore(backend: LoomStoreMemoryBackend(), configuration: c)
        let session = LoomStoreBroker(store: store).session(widget)
        let big = LoomStoreWire.apply([.set("k", .string(String(repeating: "x", count: 200)))])!
        XCTAssertEqual(call(session, big), .list([.string("error"), .string("quota"), .string("k")]))
        XCTAssertNil(store.get(widget, "k"))
        let small = LoomStoreWire.apply([.set("k", .int(1))])!
        guard case .list(let ok)? = call(session, small) else { return XCTFail() }
        XCTAssertEqual(ok.first, .string("ok"))
        for _ in 0..<3 { _ = call(session, small) }
        XCTAssertEqual(call(session, small), .list([.string("error"), .string("rate"), .null]))
    }

    func testRemovedNamespaceRefusesItsBroker() {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let session = LoomStoreBroker(store: store).session(widget)
        _ = call(session, LoomStoreWire.apply([.set("k", .int(1))])!)
        XCTAssertEqual(store.get(widget, "k"), .int(1))
        store.remove(namespace: widget)
        XCTAssertEqual(call(session, LoomStoreWire.apply([.set("k", .int(2))])!), .list([.string("error"), .string("unavailable"), .null]))
        XCTAssertNil(store.get(widget, "k"))
        XCTAssertTrue(store.namespaces.isEmpty)
    }

    func testRejectedOptimisticBatchDoesNotChangeLocalEntries() {
        let remote = LoomStoreRemote { _, reply in reply(LoomStoreWire.error(.unavailable, nil)) }
        var failure: LoomStoreError?
        remote.apply([.set("accepted", .int(9)), .set("", .int(1))]) { error, _ in failure = error }
        XCTAssertEqual(failure, .key)
        XCTAssertNil(remote.get("accepted"))
        XCTAssertEqual(remote.usage().bytes, 0)
    }

    func testFlushWaitsForInflightApplyAndPersistenceAcknowledgements() throws {
        let ok = LoomStoreWire.ok(LoomStoreUsage(bytes: 10, keys: 1, maxBytes: 4096, maxKeys: 64))
        let error = LoomStoreWire.error(.quota, "k")
        for (applyReply, persistReply, expected) in [(ok, ok, true), (error, ok, false), (Data(), ok, false), (ok, error, false)] {
            var requests: [(String, (Data) -> Void)] = []
            let remote = LoomStoreRemote { data, reply in
                let verb = LoomStoreWire.decode(data)?.asList?.first?.asString
                if verb == "load" { return reply(error) }
                requests.append((verb ?? "", reply))
            }
            remote.batchDelay = 60
            var failures: [LoomStoreError] = []
            var results: [Bool] = []
            remote.apply([.set("k", .int(1))]) { failure, _ in failures.append(failure) }
            remote.flush()
            let apply = try XCTUnwrap(requests.first)
            remote.flush { results.append($0) }
            remote.flush { results.append($0) }
            remote.apply([.set("later", .int(2))]) { _, _ in XCTFail("later write failed") }
            XCTAssertEqual(requests.map { $0.0 }, ["apply"])

            apply.1(applyReply)
            spin(1) { requests.count >= 2 }
            if applyReply == ok {
                XCTAssertTrue(results.isEmpty)
                XCTAssertTrue(failures.isEmpty)
                XCTAssertEqual(requests.map { $0.0 }, ["apply", "flush"])
                let persistence = try XCTUnwrap(requests.last)
                persistence.1(persistReply)
                spin(1) { results.count == 2 }
                XCTAssertEqual(requests.map { $0.0 }, ["apply", "flush", "apply"])
            } else {
                XCTAssertEqual(failures.count, 1)
                XCTAssertEqual(requests.map { $0.0 }, ["apply", "apply"])
            }
            XCTAssertEqual(results, [expected, expected])
            let later = try XCTUnwrap(requests.last)
            var retried: Bool?
            remote.flush { retried = $0 }
            later.1(ok)
            spin(1) { requests.last?.0 == "flush" }
            XCTAssertNil(retried)
            let retryPersistence = try XCTUnwrap(requests.last)
            XCTAssertEqual(retryPersistence.0, "flush")
            retryPersistence.1(ok)
            spin(1) { retried != nil }
            XCTAssertEqual(retried, true)
        }
    }

    func testAsyncStoreFlushPersistsLocalAndRemoteAndFailsWhenRevoked() throws {
        let backend = LoomStoreMemoryBackend()
        let store = LoomStore(backend: backend)
        let session = store.session(widget)
        let localLibs = LoomStoreLibrary.make(session)
        let doc = try LoomCompiler.compile("""
        import store
        state status = ""
        on save() {
            store.set("greeting", "hi")
            try {
                let ok = await store.flush()
                status = ok ? "flushed" : "nope"
            } catch err {
                status = "err:" + str(err)
            }
        }
        Text(status)
        """, libraries: localLibs, trust: .user)

        let localRt = LoomRuntime(document: doc, libraries: localLibs, trust: .user)
        XCTAssertTrue(localRt.handle("save"))
        spin(2) { localRt.value(of: "status") == .string("flushed") }
        XCTAssertEqual(localRt.value(of: "status"), .string("flushed"))
        XCTAssertNotNil(backend.blobs[widget.id])

        let host = ListenerHost(broker: LoomStoreBroker(store: store), namespace: widget)
        let listener = NSXPCListener.anonymous()
        listener.delegate = host
        listener.resume()
        defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = LoomStoreWire.interface()
        connection.resume()
        defer { connection.invalidate() }
        guard let proxy = connection.remoteObjectProxy as? LoomStoreXPC else { return XCTFail("no proxy") }
        let remote = LoomStoreRemote(proxy: proxy)
        remote.batchDelay = 5.0
        var ready = false
        remote.prepare { ready = true }
        spin(3) { ready }
        XCTAssertTrue(ready)

        let remoteLibs = LoomStoreLibrary.make(remote)
        let remoteRt = LoomRuntime(document: doc, libraries: remoteLibs, trust: .untrusted)
        XCTAssertTrue(remoteRt.handle("save"))
        spin(3) { remoteRt.value(of: "status") == .string("flushed") }
        XCTAssertEqual(remoteRt.value(of: "status"), .string("flushed"))
        XCTAssertEqual(store.get(widget, "greeting"), .string("hi"))

        store.remove(namespace: widget)
        let revokedRt = LoomRuntime(document: doc, libraries: localLibs, trust: .user)
        XCTAssertTrue(revokedRt.handle("save"))
        spin(2) { revokedRt.value(of: "status") == .string("err:unavailable") }
        XCTAssertEqual(revokedRt.value(of: "status"), .string("err:unavailable"))
    }
}
