import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPasskeysTests: XCTestCase {
    private final class FakeWindow: PlatformWindow {
        let frame: CGRect = .zero
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 7
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class FakeHost: WindowsPasskeyHost {
        var isSupported = true
        var queries: [WindowsAssertionQuery] = []
        var windows: [Int] = []
        var replies: [(WindowsAssertion?) -> Void] = []
        var closed: [Int] = []
        var immediateReply: WindowsAssertion?

        func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation {
            let id = queries.count
            queries.append(query)
            windows.append(window.windowNumber)
            replies.append(reply)
            if let assertion = immediateReply { reply(assertion) }
            return PlatformBlockObservation { [weak self] in self?.closed.append(id) }
        }
    }

    private let host = FakeHost()
    private let window = FakeWindow()
    private var results: [String: [PlatformPasskeyAssertion?]] = [:]
    private lazy var passkeys = WindowsPasskeys(host: host, onMain: { $0() })

    private func assertion(credentialID: Data = Data([1]), authenticatorData: Data = Data(count: 37), signature: Data = Data([2]), userID: Data = Data("2:42".utf8)) -> WindowsAssertion {
        WindowsAssertion(credentialID: credentialID, authenticatorData: authenticatorData, signature: signature, userID: userID)
    }

    private func ask(_ name: String = "a", relyingParty: String = "telegram.org", challenge: Data = Data([0xfb, 0xff, 0xfe, 0x01]), anchor: PlatformWindow? = nil) {
        passkeys.assert(relyingParty: relyingParty, challenge: challenge, anchor: anchor ?? window) { [unowned self] in self.results[name, default: []].append($0) }
    }

    func testTheClientDataIsBuiltForWindows() {
        ask()
        XCTAssertEqual(host.queries.map { String(decoding: $0.clientDataJSON, as: UTF8.self) },
                       [#"{"type":"webauthn.get","challenge":"-__-AQ","origin":"https://telegram.org","crossOrigin":false}"#])
        XCTAssertEqual(host.queries.map(\.relyingParty), ["telegram.org"])
        XCTAssertEqual(host.queries.map(\.hashAlgorithm), ["SHA-256"])
        XCTAssertEqual(host.queries.map(\.userVerification), [2])
        XCTAssertEqual(host.queries.map(\.timeoutMilliseconds), [60_000])
        XCTAssertEqual(host.windows, [7])
    }

    func testTheAssertionCarriesTheSignedClientData() {
        ask()
        host.replies[0](assertion())
        XCTAssertEqual(results["a"], [PlatformPasskeyAssertion(credentialID: Data([1]), clientDataJSON: host.queries[0].clientDataJSON, authenticatorData: Data(count: 37), signature: Data([2]), userID: Data("2:42".utf8))])
        XCTAssertEqual(host.closed, [0])
    }

    func testOnlyAPlainHostNameIsAccepted() {
        let broken = ["", ".", "telegram.org.", ".org", "a..b", "-a.org", "a-.org", "Telegram.org", "telegram.org:80", "telegram.org/", "a\",\"b", "a\\b", "a b", "a\0b", "телеграм.рф",
                      String(repeating: "a", count: 64) + ".org", Array(repeating: "abcdefg", count: 32).joined(separator: ".")]
        for name in broken { ask(name, relyingParty: name) }
        XCTAssertTrue(host.queries.isEmpty)
        for name in broken { XCTAssertEqual(results[name], [nil], name) }
        for name in ["localhost", "xn--80ak6aa92e.com", "a-1.telegram.org"] { ask(relyingParty: name) }
        XCTAssertEqual(host.queries.first?.relyingParty, "localhost")
    }

    func testNothingIsAskedWithoutAChallengeAWindowOrWindowsSupport() {
        ask("challenge", challenge: Data())
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: nil) { [unowned self] in self.results["window", default: []].append($0) }
        host.isSupported = false
        ask("support")
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertEqual(results, ["challenge": [nil], "window": [nil], "support": [nil]])
    }

    func testAnIncompleteAnswerIsNotAnAssertion() {
        let broken = [nil, assertion(credentialID: Data()), assertion(authenticatorData: Data(count: 36)), assertion(signature: Data()), assertion(userID: Data()), assertion(userID: Data(count: 65))]
        for (index, reply) in broken.enumerated() {
            ask("\(index)")
            host.replies[index](reply)
            XCTAssertEqual(results["\(index)"], [nil])
        }
    }

    func testOnlyTheFirstAnswerCounts() {
        ask()
        host.replies[0](nil)
        host.replies[0](assertion())
        XCTAssertEqual(results["a"], [nil])
    }

    func testANewRequestCancelsTheOpenOneAndWaitsForItToEnd() {
        ask("first")
        ask("second")
        ask("third")
        XCTAssertEqual(host.closed, [0])
        XCTAssertEqual(host.queries.count, 1)
        XCTAssertEqual(results, ["first": [nil], "second": [nil]])
        host.replies[0](assertion())
        XCTAssertEqual(host.queries.count, 2)
        XCTAssertEqual(results, ["first": [nil], "second": [nil]])
        host.replies[1](assertion())
        XCTAssertEqual(results["third"]?.count, 1)
        XCTAssertNotNil(results["third"]?[0])
    }

    func testAnAnswerBeforeTheCallReturnsStillEndsTheRequest() {
        host.immediateReply = assertion()
        ask("first")
        ask("second")
        XCTAssertEqual(host.closed, [0, 1])
        XCTAssertEqual(results.values.map(\.count), [1, 1])
    }

    func testAWindowClosedBeforeTheRequestStartsEndsIt() {
        var pending: [() -> Void] = []
        let passkeys = WindowsPasskeys(host: host, onMain: { pending.append($0) })
        var results: [PlatformPasskeyAssertion?] = []
        var window: FakeWindow? = FakeWindow()
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: window) { results.append($0) }
        window = nil
        XCTAssertNil(window)
        while !pending.isEmpty { pending.removeFirst()() }
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertEqual(results, [nil])
    }

    func testTheResultIsDeliveredOnTheMainQueue() {
        var pending: [() -> Void] = []
        let passkeys = WindowsPasskeys(host: host, onMain: { pending.append($0) })
        var count = 0
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: window) { _ in count += 1 }
        XCTAssertTrue(host.queries.isEmpty)
        pending.removeFirst()()
        host.replies[0](assertion())
        XCTAssertEqual([pending.count, count], [1, 0])
        pending.removeFirst()()
        XCTAssertEqual(count, 1)
    }
}
