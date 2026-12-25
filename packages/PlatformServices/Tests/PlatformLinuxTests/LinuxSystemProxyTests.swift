import Dispatch
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxSystemProxyTests: XCTestCase {
    private typealias Reply = @Sendable (PortalProxyReply) -> Void

    private final class FakeBus: PortalProxyBus, @unchecked Sendable {
        private let lock = NSLock()
        private let handler: (@Sendable (@escaping Reply) -> Void)?
        private var uris: [String] = []
        private var replies: [Reply] = []

        init(handler: (@Sendable (@escaping Reply) -> Void)? = nil) {
            self.handler = handler
        }

        func lookUpProxies(for uri: String, _ reply: @escaping Reply) {
            let handler = lock.withLock { () -> (@Sendable (@escaping Reply) -> Void)? in
                uris.append(uri)
                replies.append(reply)
                return self.handler
            }
            handler?(reply)
        }

        var recordedURIs: [String] { lock.withLock { uris } }
        var pendingReplies: Int { lock.withLock { replies.count } }

        func replyLatest(_ value: PortalProxyReply) {
            let reply = lock.withLock { replies.last }
            reply?(value)
        }

        static func immediate(_ value: PortalProxyReply) -> FakeBus {
            FakeBus { send in send(value) }
        }

        static func immediateTwice(_ first: PortalProxyReply, _ second: PortalProxyReply) -> FakeBus {
            FakeBus { send in
                send(first)
                send(second)
            }
        }

        static func never() -> FakeBus {
            FakeBus { _ in }
        }

        static func background(_ value: PortalProxyReply, on queue: DispatchQueue) -> FakeBus {
            FakeBus { send in
                queue.async { send(value) }
            }
        }
    }

    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) {
            self.value = value
        }

        var get: Value { lock.withLock { value } }

        func set(_ newValue: Value) {
            lock.withLock { value = newValue }
        }

        func mutate(_ body: (inout Value) -> Void) {
            lock.withLock { body(&value) }
        }
    }

    private final class WeakBox<Value: AnyObject> {
        weak var value: Value?

        init(_ value: Value) {
            self.value = value
        }
    }

    private final class Token: Sendable {}

    private func makeURL(_ text: String) -> URL {
        guard let url = URL(string: text) else {
            preconditionFailure("invalid test URL")
        }
        return url
    }

    private func makeProxy(
        bus: FakeBus? = nil,
        env: [String: String] = [:],
        limit: TimeInterval = 0.05,
        queue: DispatchQueue = DispatchQueue(label: "linux-system-proxy-test")
    ) -> LinuxSystemProxy {
        LinuxSystemProxy(bus: bus, environment: { env }, limit: limit, queue: queue)
    }

    private func resolveWithEnv(_ urlText: String, env: [String: String]) -> SystemProxyResolution {
        makeProxy(env: env).resolve(for: makeURL(urlText))
    }

    private func portalResult(_ entries: [String]) -> SystemProxyResolution {
        makeProxy(bus: FakeBus.immediate(.proxies(entries))).resolve(for: makeURL("https://example.com/"))
    }

    private func waitAsync(
        _ proxy: LinuxSystemProxy,
        url: URL,
        queue: DispatchQueue,
        key: DispatchSpecificKey<Bool>? = nil,
        timeout: TimeInterval = 1
    ) -> (result: SystemProxyResolution?, calls: Int, onQueue: Bool) {
        let done = expectation(description: "resolve")
        let calls = Box(0)
        let result = Box<SystemProxyResolution?>(nil)
        let onQueue = Box(false)
        proxy.resolve(for: url) { value in
            calls.mutate { $0 += 1 }
            result.set(value)
            if let key {
                onQueue.set(DispatchQueue.getSpecific(key: key) == true)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: timeout)
        queue.sync {}
        return (result.get, calls.get, onQueue.get)
    }

    private func startCaptured(
        _ proxy: LinuxSystemProxy,
        url: URL,
        expectation: XCTestExpectation
    ) -> WeakBox<Token> {
        let token = Token()
        proxy.resolve(for: url) { _ in
            _ = token
            expectation.fulfill()
        }
        return WeakBox(token)
    }

    func testAsyncAnswersOnQueueAfterReturningAndOnce() {
        let queue = DispatchQueue(label: "async-once")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let proxy = makeProxy(bus: FakeBus.immediate(.proxies(["direct://"])), queue: queue)
        let url = makeURL("https://example.com/")
        let done = expectation(description: "resolve")
        let calls = Box(0)
        let result = Box<SystemProxyResolution?>(nil)
        let onQueue = Box(false)
        queue.sync {
            proxy.resolve(for: url) { value in
                calls.mutate { $0 += 1 }
                result.set(value)
                onQueue.set(DispatchQueue.getSpecific(key: key) == true)
                done.fulfill()
            }
            XCTAssertEqual(calls.get, 0)
        }
        wait(for: [done], timeout: 1)
        queue.sync {}
        XCTAssertEqual(calls.get, 1)
        XCTAssertEqual(result.get, .direct)
        XCTAssertTrue(onQueue.get)
    }

    func testAsyncSecondReplyAndLateReplyAreIgnored() {
        let queue = DispatchQueue(label: "async-double")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let twice = FakeBus.immediateTwice(.proxies(["socks5://first:1080"]), .proxies(["direct://"]))
        let proxy = makeProxy(bus: twice, queue: queue)
        let first = waitAsync(proxy, url: makeURL("https://example.com/"), queue: queue, key: key)
        XCTAssertEqual(first.result, .socks5(SystemProxyEndpoint(host: "first", port: 1080)))
        XCTAssertEqual(first.calls, 1)
        XCTAssertTrue(first.onQueue)

        let never = FakeBus.never()
        let lateProxy = makeProxy(bus: never, env: ["https_proxy": "socks5://env:1080"], limit: 0.05, queue: queue)
        let done = expectation(description: "timeout")
        let calls = Box(0)
        let result = Box<SystemProxyResolution?>(nil)
        let start = Date()
        lateProxy.resolve(for: makeURL("https://example.com/")) { value in
            calls.mutate { $0 += 1 }
            result.set(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.03)
        queue.sync {}
        XCTAssertEqual(result.get, .unavailable)
        XCTAssertEqual(calls.get, 1)
        never.replyLatest(.proxies(["socks5://late:1080"]))
        queue.sync {}
        XCTAssertEqual(result.get, .unavailable)
        XCTAssertEqual(calls.get, 1)
    }

    func testAsyncReleasesCompletionAfterAnswerAndAfterTimeout() {
        let queue = DispatchQueue(label: "async-release")
        let immediate = makeProxy(bus: FakeBus.immediate(.failed), queue: queue)
        let answered = expectation(description: "answered")
        let answeredToken = startCaptured(immediate, url: makeURL("https://example.com/"), expectation: answered)
        wait(for: [answered], timeout: 1)
        queue.sync {}
        XCTAssertNil(answeredToken.value)

        let never = FakeBus.never()
        let timeoutProxy = makeProxy(bus: never, limit: 0.05, queue: queue)
        let timedOut = expectation(description: "timed out")
        let timeoutToken = startCaptured(timeoutProxy, url: makeURL("https://example.com/"), expectation: timedOut)
        wait(for: [timedOut], timeout: 1)
        queue.sync {}
        XCTAssertNil(timeoutToken.value)
        XCTAssertEqual(never.pendingReplies, 1)
    }

    func testAsyncBusAnswersFromAnotherThreadAndUsesQueue() {
        let replyQueue = DispatchQueue(label: "reply-thread")
        let queue = DispatchQueue(label: "async-thread")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let bus = FakeBus.background(.proxies(["socks5://thread:9050"]), on: replyQueue)
        let proxy = makeProxy(bus: bus, queue: queue)
        let outcome = waitAsync(proxy, url: makeURL("https://example.com/"), queue: queue, key: key)
        XCTAssertEqual(outcome.result, .socks5(SystemProxyEndpoint(host: "thread", port: 9050)))
        XCTAssertEqual(outcome.calls, 1)
        XCTAssertTrue(outcome.onQueue)
    }

    func testAsyncBusNilAndMissingUseEnvironmentAndFailedIsUnavailable() {
        let queue = DispatchQueue(label: "async-env")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let env = ["https_proxy": "socks5://env:1080"]
        let nilBus = waitAsync(makeProxy(bus: nil, env: env, queue: queue), url: makeURL("https://example.com/"), queue: queue, key: key)
        XCTAssertEqual(nilBus.result, .socks5(SystemProxyEndpoint(host: "env", port: 1080)))
        XCTAssertEqual(nilBus.calls, 1)
        XCTAssertTrue(nilBus.onQueue)

        let missing = waitAsync(makeProxy(bus: FakeBus.immediate(.missing), env: env, queue: queue), url: makeURL("https://example.com/"), queue: queue, key: key)
        XCTAssertEqual(missing.result, .socks5(SystemProxyEndpoint(host: "env", port: 1080)))
        XCTAssertEqual(missing.calls, 1)

        let failed = waitAsync(makeProxy(bus: FakeBus.immediate(.failed), env: env, queue: queue), url: makeURL("https://example.com/"), queue: queue, key: key)
        XCTAssertEqual(failed.result, .unavailable)
        XCTAssertEqual(failed.calls, 1)

        let missingBypass = waitAsync(
            makeProxy(bus: FakeBus.immediate(.missing), env: ["https_proxy": "socks5://env:1080", "no_proxy": "example.com"], queue: queue),
            url: makeURL("https://example.com/"),
            queue: queue,
            key: key
        )
        XCTAssertEqual(missingBypass.result, .direct)
        XCTAssertEqual(missingBypass.calls, 1)
    }

    func testAsyncURLWithoutHostIsDirectWithoutBusOrEnvironment() {
        let queue = DispatchQueue(label: "async-no-host")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let envCalls = Box(0)
        let bus = FakeBus.immediate(.proxies(["socks5://unused:1080"]))
        let proxy = LinuxSystemProxy(
            bus: bus,
            environment: {
                envCalls.mutate { $0 += 1 }
                return ["https_proxy": "socks5://env:1080"]
            },
            limit: 0.05,
            queue: queue
        )
        let outcome = waitAsync(proxy, url: makeURL("file:///tmp/file"), queue: queue, key: key)
        XCTAssertEqual(outcome.result, .direct)
        XCTAssertEqual(outcome.calls, 1)
        XCTAssertTrue(outcome.onQueue)
        XCTAssertEqual(bus.recordedURIs, [])
        XCTAssertEqual(envCalls.get, 0)
    }

    func testSyncAnswersSynchronouslyInsideLookUpProxies() {
        let proxy = makeProxy(bus: FakeBus.immediate(.proxies(["socks5://sync:1080"])))
        XCTAssertEqual(proxy.resolve(for: makeURL("https://example.com/")), .socks5(SystemProxyEndpoint(host: "sync", port: 1080)))
        let failed = makeProxy(bus: FakeBus.immediate(.failed), env: ["https_proxy": "socks5://env:1080"])
        XCTAssertEqual(failed.resolve(for: makeURL("https://example.com/")), .unavailable)
        let twice = makeProxy(bus: FakeBus.immediateTwice(.proxies(["socks5://first:1080"]), .proxies(["direct://"])))
        XCTAssertEqual(twice.resolve(for: makeURL("https://example.com/")), .socks5(SystemProxyEndpoint(host: "first", port: 1080)))
    }

    func testSyncWaitsForReplyFromAnotherThread() {
        let replyQueue = DispatchQueue(label: "sync-reply")
        let bus = FakeBus.background(.proxies(["socks5://thread:1080"]), on: replyQueue)
        let proxy = makeProxy(bus: bus, limit: 0.5)
        XCTAssertEqual(proxy.resolve(for: makeURL("https://example.com/")), .socks5(SystemProxyEndpoint(host: "thread", port: 1080)))
    }

    func testSyncTimesOutAtLimitAndIgnoresLateReply() {
        let bus = FakeBus.never()
        let proxy = makeProxy(bus: bus, env: ["https_proxy": "socks5://env:1080"], limit: 0.05)
        let start = Date()
        let result = proxy.resolve(for: makeURL("https://example.com/"))
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(result, .unavailable)
        XCTAssertGreaterThanOrEqual(elapsed, 0.03)
        XCTAssertLessThan(elapsed, 1)
        bus.replyLatest(.proxies(["socks5://late:1080"]))
        XCTAssertEqual(bus.pendingReplies, 1)
    }

    func testSyncWorksWhenItsQueueIsBusy() {
        let queue = DispatchQueue(label: "sync-busy")
        let bus = FakeBus.background(.proxies(["direct://"]), on: DispatchQueue(label: "sync-other"))
        let proxy = makeProxy(bus: bus, limit: 0.5, queue: queue)
        let done = expectation(description: "sync")
        let result = Box<SystemProxyResolution?>(nil)
        queue.async {
            result.set(proxy.resolve(for: self.makeURL("https://example.com/")))
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(result.get, .direct)
    }

    func testSyncBusNilAndMissingUseEnvironment() {
        let env = ["https_proxy": "socks5://env:1080"]
        XCTAssertEqual(makeProxy(env: env).resolve(for: makeURL("https://example.com/")), .socks5(SystemProxyEndpoint(host: "env", port: 1080)))
        XCTAssertEqual(
            makeProxy(bus: FakeBus.immediate(.missing), env: env).resolve(for: makeURL("https://example.com/")),
            .socks5(SystemProxyEndpoint(host: "env", port: 1080))
        )
        XCTAssertEqual(
            makeProxy(bus: FakeBus.immediate(.missing), env: ["https_proxy": "socks5://env:1080", "no_proxy": "example.com"])
                .resolve(for: makeURL("https://example.com/")),
            .direct
        )
    }

    func testPortalDirectAndSocksEntriesStopInOrder() {
        XCTAssertEqual(portalResult(["direct://"]), .direct)
        XCTAssertEqual(portalResult(["DiReCt://"]), .direct)
        XCTAssertEqual(portalResult(["socks5://host:1080"]), .socks5(SystemProxyEndpoint(host: "host", port: 1080)))
        XCTAssertEqual(portalResult(["socks5h://host:9050", "direct://"]), .socks5(SystemProxyEndpoint(host: "host", port: 9050)))
        XCTAssertEqual(portalResult(["socks://host"]), .socks5(SystemProxyEndpoint(host: "host", port: 1080)))
        XCTAssertEqual(portalResult(["SOCKS5://host:1080"]), .socks5(SystemProxyEndpoint(host: "host", port: 1080)))
        XCTAssertEqual(
            portalResult(["http://proxy:8080", "socks5://127.0.0.1:1080", "direct://"]),
            .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080))
        )
        XCTAssertEqual(portalResult(["direct://", "socks5://host:1080"]), .direct)
        XCTAssertEqual(
            portalResult(["socks5://user:pass@host:9050/path?x=1#y"]),
            .socks5(SystemProxyEndpoint(host: "host", port: 9050))
        )
    }

    func testPortalUnusableEntriesAreRememberedAndContinue() {
        XCTAssertEqual(portalResult([]), .unavailable)
        XCTAssertEqual(portalResult([""]), .unavailable)
        XCTAssertEqual(portalResult(["https://proxy:443"]), .unavailable)
        XCTAssertEqual(portalResult(["proxy:8080"]), .unavailable)
        XCTAssertEqual(portalResult(["http://"]), .unavailable)
        XCTAssertEqual(portalResult(["http://proxy:0", "direct://"]), .unavailable)
        XCTAssertEqual(portalResult(["http://user:pass@proxy:8080", "direct://"]), .unavailable)
        XCTAssertEqual(portalResult(["socks4://host:1080"]), .unavailable)
        XCTAssertEqual(portalResult(["socks4a://host:1080"]), .unavailable)
        XCTAssertEqual(portalResult(["ftp://host:1080"]), .unavailable)
        XCTAssertEqual(portalResult(["not-a-url"]), .unavailable)
        XCTAssertEqual(portalResult([" socks5://host:1080 "]), .unavailable)
        XCTAssertEqual(portalResult(["socks5://"]), .unavailable)
        XCTAssertEqual(portalResult(["socks5://host:0"]), .unavailable)
        XCTAssertEqual(portalResult(["not-a-url", "direct://"]), .unavailable)
        XCTAssertEqual(portalResult(["socks5://bad:0", "direct://"]), .unavailable)
        XCTAssertEqual(
            portalResult(["socks5://bad:0", "socks5://good:1080"]),
            .socks5(SystemProxyEndpoint(host: "good", port: 1080))
        )
        XCTAssertEqual(
            portalResult(["https://proxy:443", "direct://", "socks5://good:1080"]),
            .unavailable
        )
    }

    func testAnHTTPProxyIsUsedWhenThePortalNamesNoSocksProxy() {
        let http = SystemProxyResolution.http(SystemProxyEndpoint(host: "proxy", port: 8080)), socks = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "good", port: 1080))
        for entries in [["http://proxy:8080"], ["HTTP://proxy:8080/", "direct://"], ["http://proxy:8080", "http://other:8080"], ["http://proxy:8080", "direct://", "socks5://good:1080"], ["https://other:443", "http://proxy:8080", "direct://"], ["socks5://bad:0", "http://proxy:8080"]] {
            XCTAssertEqual(portalResult(entries), http, "\(entries)")
        }
        XCTAssertEqual(portalResult(["http://[2001:db8::1]"]), .http(SystemProxyEndpoint(host: "2001:db8::1", port: 80)))
        XCTAssertEqual(portalResult(["socks5://good:1080", "http://proxy:8080"]), socks)
        XCTAssertEqual(portalResult(["direct://", "http://proxy:8080"]), .direct)
        XCTAssertEqual(portalResult(["http://proxy:8080/" + String(repeating: "a", count: 2048)]), .unavailable)
    }

    func testPortalEntryLengthLimit() {
        let suffix = String(repeating: "a", count: 2048 - "socks5://host:1080/".count)
        let exact = "socks5://host:1080/" + suffix
        let longer = exact + "a"
        XCTAssertEqual(exact.count, 2048)
        XCTAssertEqual(longer.count, 2049)
        XCTAssertEqual(portalResult([exact]), .socks5(SystemProxyEndpoint(host: "host", port: 1080)))
        XCTAssertEqual(portalResult([longer]), .unavailable)
        XCTAssertEqual(portalResult([longer, "socks5://good:1080"]), .socks5(SystemProxyEndpoint(host: "good", port: 1080)))
        XCTAssertEqual(portalResult([longer, "direct://"]), .unavailable)
    }

    func testPortalEntryCountLimit() {
        let unusable = Array(repeating: "https://bad:8080", count: 64)
        XCTAssertEqual(portalResult(unusable + ["socks5://good:1080"]), .unavailable)
        XCTAssertEqual(portalResult(Array(unusable.prefix(63)) + ["socks5://good:1080"]), .socks5(SystemProxyEndpoint(host: "good", port: 1080)))
        XCTAssertEqual(portalResult(Array(unusable.prefix(63)) + ["socks5://good:1080", "direct://"]), .socks5(SystemProxyEndpoint(host: "good", port: 1080)))
        XCTAssertEqual(portalResult(Array(unusable.prefix(62)) + ["direct://", "socks5://good:1080"]), .unavailable)
    }

    func testNoProxyDoesNotApplyToPortalAnswers() {
        let bus = FakeBus.immediate(.proxies(["socks5://portal:1080"]))
        let proxy = makeProxy(bus: bus, env: ["no_proxy": "*"])
        XCTAssertEqual(proxy.resolve(for: makeURL("https://example.com/")), .socks5(SystemProxyEndpoint(host: "portal", port: 1080)))
        let unusable = FakeBus.immediate(.proxies(["https://proxy:8080", "direct://"]))
        XCTAssertEqual(makeProxy(bus: unusable, env: ["no_proxy": "*"]).resolve(for: makeURL("https://example.com/")), .unavailable)
    }

    func testBusURIContainsOnlySchemeHostAndPort() {
        let cases: [(String, String)] = [
            ("https://user:pass@149.154.167.50:443/path?x=1#frag", "https://149.154.167.50:443/"),
            ("https://example.com/some/path", "https://example.com/"),
            ("http://example.com:8080/foo", "http://example.com:8080/"),
            ("ws://example.com/socket?x=1", "http://example.com/"),
            ("wss://example.com:8443/x", "https://example.com:8443/"),
            ("https://[::1]:8443/x", "https://[::1]:8443/"),
            ("https://[2001:db8::1]/x", "https://[2001:db8::1]/"),
        ]
        for (input, expected) in cases {
            let bus = FakeBus.immediate(.proxies(["direct://"]))
            let proxy = makeProxy(bus: bus)
            XCTAssertEqual(proxy.resolve(for: makeURL(input)), .direct, input)
            XCTAssertEqual(bus.recordedURIs, [expected], input)
        }
    }

    func testURLWithoutHostIsDirectWithoutBus() {
        let bus = FakeBus.immediate(.failed)
        let envCalls = Box(0)
        let proxy = LinuxSystemProxy(
            bus: bus,
            environment: {
                envCalls.mutate { $0 += 1 }
                return [:]
            },
            limit: 0.05,
            queue: DispatchQueue(label: "no-host-sync")
        )
        XCTAssertEqual(proxy.resolve(for: makeURL("file:///tmp/file")), .direct)
        XCTAssertEqual(bus.recordedURIs, [])
        XCTAssertEqual(envCalls.get, 0)
        XCTAssertEqual(proxy.resolve(for: makeURL("mailto:user@example.com")), .direct)
        XCTAssertEqual(bus.recordedURIs, [])
    }

    func testSocksEndpointParsingValidCases() {
        let cases: [(String, SystemProxyEndpoint)] = [
            ("socks5://user:pass@host:1080/path?x=1#y", SystemProxyEndpoint(host: "host", port: 1080)),
            ("socks5h://host:1", SystemProxyEndpoint(host: "host", port: 1)),
            ("socks://host:65535", SystemProxyEndpoint(host: "host", port: 65535)),
            ("socks5://host", SystemProxyEndpoint(host: "host", port: 1080)),
            ("socks5://[::1]:1080", SystemProxyEndpoint(host: "::1", port: 1080)),
            ("socks5://[2001:db8::1]", SystemProxyEndpoint(host: "2001:db8::1", port: 1080)),
            ("socks5://user:pass@[::1]:9050/", SystemProxyEndpoint(host: "::1", port: 9050)),
            (" socks5://host:1080 ", SystemProxyEndpoint(host: "host", port: 1080)),
            ("SOCKS5://host:1080", SystemProxyEndpoint(host: "host", port: 1080)),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(resolveWithEnv("https://example.com/", env: ["https_proxy": input]), .socks5(expected), input)
        }
    }

    func testSocksEndpointParsingInvalidCases() {
        let invalid = [
            "socks5://host:0",
            "socks5://host:65536",
            "socks5://host:-1",
            "socks5://host:+80",
            "socks5://host:80x",
            "socks5://host:",
            "socks5://host: 80",
            "socks5://ho st:1080",
            "socks5://host\u{01}:1080",
            "socks5://:1080",
            "socks5://",
            "socks5://::1",
            "socks5://::1:1080",
            "socks5://[::1:1080",
            "socks5://[::1]junk",
            "socks5://[bad]:1080",
            "socks5://[::1]:99999",
            "socks5://[127.0.0.1]:1080",
            "socks5://host:８０",
            "socks5://host:1080:20",
        ]
        for input in invalid {
            XCTAssertEqual(resolveWithEnv("https://example.com/", env: ["https_proxy": input]), .unavailable, input)
        }
    }

    func testEnvironmentSelectionForHTTPS() {
        let target = "https://example.com/"
        let lower = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "lower", port: 1080))
        let upper = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "upper", port: 1080))
        let all = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "all", port: 1080))
        let upperAll = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "ALL", port: 1080))
        let full = [
            "https_proxy": "socks5://lower:1080",
            "HTTPS_PROXY": "socks5://upper:1080",
            "all_proxy": "socks5://all:1080",
            "ALL_PROXY": "socks5://ALL:1080",
        ]
        XCTAssertEqual(resolveWithEnv(target, env: full), lower)
        XCTAssertEqual(resolveWithEnv(target, env: ["HTTPS_PROXY": "socks5://upper:1080", "all_proxy": "socks5://all:1080"]), upper)
        XCTAssertEqual(resolveWithEnv(target, env: ["all_proxy": "socks5://all:1080", "ALL_PROXY": "socks5://ALL:1080"]), all)
        XCTAssertEqual(resolveWithEnv(target, env: ["ALL_PROXY": "socks5://ALL:1080"]), upperAll)
        XCTAssertEqual(
            resolveWithEnv(target, env: ["https_proxy": "   ", "HTTPS_PROXY": " socks5://upper:1080 "]),
            upper
        )
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "", "all_proxy": "socks5://all:1080"]), all)
        XCTAssertEqual(resolveWithEnv(target, env: [:]), .direct)
    }

    func testEnvironmentSelectionForHTTPIgnoresUppercaseHTTPProxy() {
        let target = "http://example.com/"
        XCTAssertEqual(resolveWithEnv(target, env: ["HTTP_PROXY": "socks5://upper:1080"]), .direct)
        XCTAssertEqual(
            resolveWithEnv(target, env: ["HTTP_PROXY": "socks5://upper:1080", "all_proxy": "socks5://all:1080"]),
            .socks5(SystemProxyEndpoint(host: "all", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv(target, env: ["http_proxy": "socks5://lower:1080", "HTTP_PROXY": "socks5://upper:9000"]),
            .socks5(SystemProxyEndpoint(host: "lower", port: 1080))
        )
        XCTAssertEqual(resolveWithEnv(target, env: ["http_proxy": " ", "HTTP_PROXY": "socks5://upper:1080"]), .direct)
        XCTAssertEqual(
            resolveWithEnv(target, env: ["ALL_PROXY": "socks5://ALL:1080"]),
            .socks5(SystemProxyEndpoint(host: "ALL", port: 1080))
        )
    }

    func testEnvironmentSelectionForOtherSchemesAndWebSockets() {
        let ftp = "ftp://example.com/"
        XCTAssertEqual(resolveWithEnv(ftp, env: ["https_proxy": "socks5://https:1080"]), .direct)
        XCTAssertEqual(resolveWithEnv(ftp, env: ["http_proxy": "socks5://http:1080"]), .direct)
        XCTAssertEqual(
            resolveWithEnv(ftp, env: ["all_proxy": "socks5://all:1080", "ALL_PROXY": "socks5://ALL:1080"]),
            .socks5(SystemProxyEndpoint(host: "all", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv(ftp, env: ["ALL_PROXY": "socks5://ALL:1080"]),
            .socks5(SystemProxyEndpoint(host: "ALL", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv("ws://example.com/", env: ["http_proxy": "socks5://ws:1080"]),
            .socks5(SystemProxyEndpoint(host: "ws", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv("wss://example.com/", env: ["https_proxy": "socks5://wss:1080"]),
            .socks5(SystemProxyEndpoint(host: "wss", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv("ws://example.com/", env: ["all_proxy": "socks5://wsall:1080"]),
            .socks5(SystemProxyEndpoint(host: "wsall", port: 1080))
        )
    }

    func testAnHTTPProxyOfTheEnvironment() {
        let proxies: [(String, String, UInt16)] = [("http://proxy:8080", "proxy", 8080), (" HTTP://proxy:8080/ ", "proxy", 8080), ("http://proxy", "proxy", 80), ("proxy:8080", "proxy", 8080), ("http://[::1]:3128", "::1", 3128)]
        for (text, host, port) in proxies {
            for name in ["https_proxy", "HTTPS_PROXY", "all_proxy"] {
                XCTAssertEqual(resolveWithEnv("https://example.com/", env: [name: text]), .http(SystemProxyEndpoint(host: host, port: port)), "\(name)=\(text)")
            }
        }
        XCTAssertEqual(resolveWithEnv("https://example.com/", env: ["https_proxy": "http://proxy:8080", "no_proxy": "example.com"]), .direct)
        XCTAssertEqual(resolveWithEnv("https://example.com/", env: ["http_proxy": "http://proxy:8080"]), .direct)
    }

    func testEnvironmentRejectsEverythingElse() {
        let target = "https://example.com/"
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "https://proxy:443"]), .unavailable)
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "http://user:pass@proxy:8080"]), .unavailable)
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "http://proxy:0"]), .unavailable)
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "socks4://host:1080"]), .unavailable)
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "ftp://host:1080"]), .unavailable)
        XCTAssertEqual(resolveWithEnv(target, env: ["https_proxy": "socks5://host:0"]), .unavailable)
    }

    func testNoProxyWildcardAndSeparators() {
        XCTAssertEqual(resolveWithEnv("https://anything.example/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "*"]), .direct)
        XCTAssertEqual(resolveWithEnv("https://[2001:db8::1]/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "*"]), .direct)
        let list = "alpha.test,beta.test gamma.test\tdelta.test\necho.test"
        for host in ["alpha.test", "beta.test", "gamma.test", "delta.test", "echo.test"] {
            XCTAssertEqual(
                resolveWithEnv("https://\(host)/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": list]),
                .direct,
                host
            )
        }
        XCTAssertEqual(
            resolveWithEnv("https://other.test/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "alpha.test, beta.test"]),
            .socks5(SystemProxyEndpoint(host: "proxy", port: 1080))
        )
        XCTAssertEqual(
            resolveWithEnv("https://example.com/", env: ["https_proxy": "socks5://proxy:1080", "NO_PROXY": "example.com"]),
            .direct
        )
        XCTAssertEqual(
            resolveWithEnv("https://example.com/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "   ", "NO_PROXY": "example.com"]),
            .direct
        )
        XCTAssertEqual(
            resolveWithEnv("https://example.com/", env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "other.test", "NO_PROXY": "example.com"]),
            .socks5(SystemProxyEndpoint(host: "proxy", port: 1080))
        )
    }

    func testNoProxyNameMatching() {
        let base = ["https_proxy": "socks5://proxy:1080"]
        func env(_ noProxy: String) -> [String: String] {
            var values = base
            values["no_proxy"] = noProxy
            return values
        }
        let proxy = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "proxy", port: 1080))
        for rule in ["example.com", ".example.com", "EXAMPLE.COM."] {
            XCTAssertEqual(resolveWithEnv("https://example.com/", env: env(rule)), .direct, rule)
            XCTAssertEqual(resolveWithEnv("https://a.example.com/", env: env(rule)), .direct, rule)
            XCTAssertEqual(resolveWithEnv("https://a.b.example.com/", env: env(rule)), .direct, rule)
            XCTAssertEqual(resolveWithEnv("https://badexample.com/", env: env(rule)), proxy, rule)
            XCTAssertEqual(resolveWithEnv("https://example.com.evil/", env: env(rule)), proxy, rule)
        }
        XCTAssertEqual(resolveWithEnv("https://www.Example.COM/", env: env("example.com")), .direct)
        XCTAssertEqual(resolveWithEnv("https://example.com./", env: env("example.com")), .direct)
        XCTAssertEqual(resolveWithEnv("https://example.com/", env: env("example.com..")), proxy)
        XCTAssertEqual(resolveWithEnv("https://localhost/", env: env("localhost")), .direct)
        XCTAssertEqual(resolveWithEnv("https://a.localhost/", env: env("localhost")), .direct)
        XCTAssertEqual(resolveWithEnv("https://badlocalhost/", env: env("localhost")), proxy)
    }

    func testNoProxyIPAddressMatching() {
        let base = ["https_proxy": "socks5://proxy:1080"]
        func env(_ noProxy: String) -> [String: String] {
            var values = base
            values["no_proxy"] = noProxy
            return values
        }
        let proxy = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "proxy", port: 1080))
        XCTAssertEqual(resolveWithEnv("https://127.0.0.1/", env: env("127.0.0.1")), .direct)
        XCTAssertEqual(resolveWithEnv("https://127.0.0.2/", env: env("127.0.0.1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://[0:0:0:0:0:0:0:1]/", env: env("::1")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[::1]/", env: env("[0:0:0:0:0:0:0:1]")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[2001:0db8:0:0:0:0:0:1]/", env: env("2001:db8::1")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[::ffff:127.0.0.1]/", env: env("127.0.0.1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.1/", env: env("0.0.1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.1/", env: env("1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.1.example.com/", env: env("10.0.0.1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.1/", env: env("010.0.0.1")), proxy)
        XCTAssertEqual(resolveWithEnv("https://010.0.0.1/", env: env("10.0.0.1")), proxy)
    }

    func testNoProxyCIDRAndPorts() {
        let base = [
            "https_proxy": "socks5://proxy:1080",
            "http_proxy": "socks5://proxy:1080",
        ]
        func env(_ noProxy: String) -> [String: String] {
            var values = base
            values["no_proxy"] = noProxy
            return values
        }
        let proxy = SystemProxyResolution.socks5(SystemProxyEndpoint(host: "proxy", port: 1080))
        XCTAssertEqual(resolveWithEnv("https://10.1.2.3/", env: env("10.0.0.0/8")), .direct)
        XCTAssertEqual(resolveWithEnv("https://10.255.255.255/", env: env("10.0.0.0/8")), .direct)
        XCTAssertEqual(resolveWithEnv("https://11.0.0.1/", env: env("10.0.0.0/8")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.0/", env: env("10.0.0.0/32")), .direct)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.1/", env: env("10.0.0.0/32")), proxy)
        XCTAssertEqual(resolveWithEnv("https://1.2.3.4/", env: env("0.0.0.0/0")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[fd12::1]/", env: env("0.0.0.0/0")), proxy)
        XCTAssertEqual(resolveWithEnv("https://[fd12::1]/", env: env("fd00::/8")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[fe00::1]/", env: env("fd00::/8")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.1.2.3/", env: env("fd00::/8")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.0.0.0/", env: env("10.0.0.0/33")), proxy)
        XCTAssertEqual(resolveWithEnv("https://[fd00::]/", env: env("fd00::/128")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[fd00::]/", env: env("fd00::/129")), proxy)
        for invalid in ["10.0.0.0/33", "10.0.0.0/-1", "10.0.0.0/abc", "fd00::/129", "10.0.0.01/8", "256.0.0.0/8", "::ffff:010.0.0.1"] {
            XCTAssertEqual(resolveWithEnv("https://10.0.0.1/", env: env(invalid)), proxy, invalid)
            XCTAssertEqual(resolveWithEnv("https://[fd00::1]/", env: env(invalid)), proxy, invalid)
        }
        XCTAssertEqual(resolveWithEnv("https://example.com:8080/", env: env("example.com:8080")), .direct)
        XCTAssertEqual(resolveWithEnv("https://example.com:9090/", env: env("example.com:8080")), proxy)
        XCTAssertEqual(resolveWithEnv("https://example.com/", env: env("example.com:8080")), proxy)
        XCTAssertEqual(resolveWithEnv("https://example.com/", env: env("example.com:443")), .direct)
        XCTAssertEqual(resolveWithEnv("https://example.com:443/", env: env("example.com:443")), .direct)
        XCTAssertEqual(resolveWithEnv("http://example.com/", env: env("example.com:443")), proxy)
        XCTAssertEqual(resolveWithEnv("http://example.com/", env: env("example.com:80")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[::1]:8443/", env: env("[::1]:8443")), .direct)
        XCTAssertEqual(resolveWithEnv("https://[::1]/", env: env("[::1]:8443")), proxy)
        XCTAssertEqual(resolveWithEnv("https://10.1.2.3/", env: env("10.0.0.0/8:443")), .direct)
        XCTAssertEqual(resolveWithEnv("http://10.1.2.3/", env: env("10.0.0.0/8:443")), proxy)
        XCTAssertEqual(resolveWithEnv("https://[fd12::1]/", env: env("fd00::/8:443")), .direct)
        XCTAssertEqual(resolveWithEnv("http://[fd12::1]/", env: env("fd00::/8:443")), proxy)
        XCTAssertEqual(resolveWithEnv("https://example.com:443/", env: env("example.com:99999")), proxy)
        XCTAssertEqual(resolveWithEnv("https://example.com:443/", env: env("example.com:abc")), proxy)
    }

    func testCurrentSettingsWithoutBus() {
        XCTAssertEqual(
            makeProxy(env: [
                "https_proxy": " socks5://user:pass@proxy:1080 ",
                "no_proxy": " localhost, .example.com ",
            ]).currentSettings(),
            SystemProxySettings(proxy: "socks5://proxy:1080", proxyBypass: "localhost, .example.com")
        )
        XCTAssertEqual(
            makeProxy(env: [
                "HTTPS_PROXY": "http://upper:8080",
                "all_proxy": "http://all:8080",
            ]).currentSettings(),
            SystemProxySettings(proxy: "http://upper:8080", proxyBypass: nil)
        )
        XCTAssertEqual(
            makeProxy(env: ["all_proxy": "http://all:8080"]).currentSettings(),
            SystemProxySettings(proxy: "http://all:8080", proxyBypass: nil)
        )
        XCTAssertEqual(
            makeProxy(env: ["http_proxy": "http://http:8080"]).currentSettings(),
            SystemProxySettings()
        )
        XCTAssertEqual(
            makeProxy(env: [:]).currentSettings(),
            SystemProxySettings()
        )
        XCTAssertEqual(
            makeProxy(env: ["https_proxy": "   ", "no_proxy": "  "]).currentSettings(),
            SystemProxySettings()
        )
        XCTAssertEqual(
            makeProxy(env: ["https_proxy": "http://user:secret@proxy:8080/path"]).currentSettings(),
            SystemProxySettings(proxy: "http://proxy:8080/path", proxyBypass: nil)
        )
        XCTAssertEqual(
            makeProxy(env: ["https_proxy": "socks5://user:pass@[::1]:1080"]).currentSettings(),
            SystemProxySettings(proxy: "socks5://[::1]:1080", proxyBypass: nil)
        )
        XCTAssertEqual(
            makeProxy(env: ["https_proxy": "socks5://proxy:1080", "no_proxy": "   ", "NO_PROXY": "localhost"]).currentSettings(),
            SystemProxySettings(proxy: "socks5://proxy:1080", proxyBypass: "localhost")
        )
    }

    func testCurrentSettingsWithBusIsEmpty() {
        let env = [
            "https_proxy": "socks5://proxy:1080",
            "no_proxy": "localhost",
        ]
        XCTAssertEqual(makeProxy(bus: FakeBus.never(), env: env).currentSettings(), SystemProxySettings())
        XCTAssertEqual(makeProxy(bus: FakeBus.immediate(.proxies(["direct://"])), env: env).currentSettings(), SystemProxySettings())
    }
}
