import PlatformLinux
import PlatformServices
import XCTest

final class PortalCapturePermissionsTests: XCTestCase {
    private final class FakeBus: PortalCameraBus {
        let uniqueName = ":1.42"
        var tokens: [String] = []
        var replies: [(String?) -> Void] = []
        var responses: [Int: (handle: String, handler: (UInt32) -> Void)] = [:]
        var losses: [Int: () -> Void] = [:]
        private var lastObserver = 0

        func accessCamera(token: String, reply: @escaping (String?) -> Void) {
            tokens.append(token)
            replies.append(reply)
        }

        func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
            lastObserver += 1
            let id = lastObserver
            responses[id] = (handle, handler)
            return PlatformBlockObservation { [weak self] in self?.responses[id] = nil }
        }

        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            lastObserver += 1
            let id = lastObserver
            losses[id] = handler
            return PlatformBlockObservation { [weak self] in self?.losses[id] = nil }
        }

        var handle: String { "/org/freedesktop/portal/desktop/request/1_42/\(tokens.last ?? "")" }

        func respond(_ code: UInt32, handle: String? = nil) {
            let handle = handle ?? self.handle
            responses.values.filter { $0.handle == handle }.forEach { $0.handler(code) }
        }
    }

    private let bus = FakeBus()
    private var answers: [Bool] = []
    private lazy var permissions = PortalCapturePermissions(bus: bus, deliver: { $0() })

    private func request() { permissions.request(.video) { [unowned self] in self.answers.append($0) } }

    private func assertIdle(_ expected: [Bool], _ status: PlatformPermissionStatus, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(answers, expected, file: file, line: line)
        XCTAssertEqual(permissions.status(of: .video), status, file: file, line: line)
        XCTAssertTrue(bus.responses.isEmpty && bus.losses.isEmpty, file: file, line: line)
    }

    func testTheCameraIsGrantedOnlyByThePortalAnswer() {
        XCTAssertEqual(permissions.status(of: .video), .undetermined)
        request()
        bus.replies.removeFirst()(bus.handle)
        XCTAssertEqual(permissions.status(of: .video), .undetermined)
        XCTAssertEqual(answers, [])
        bus.respond(0)
        bus.respond(0)
        assertIdle([true], .granted)
        request()
        XCTAssertEqual(bus.tokens.count, 1)
        assertIdle([true, true], .granted)
    }

    func testARefusalCanBeAskedAgain() {
        request()
        bus.replies.removeFirst()(bus.handle)
        bus.respond(1)
        assertIdle([false], .denied)
        request()
        XCTAssertEqual(Set(bus.tokens).count, 2)
        bus.replies.removeFirst()(bus.handle)
        bus.respond(0)
        assertIdle([false, true], .granted)
    }

    func testFailuresRefuseWithoutRememberingADenial() {
        request()
        bus.replies.removeFirst()(nil)
        assertIdle([false], .undetermined)
        request()
        bus.replies.removeFirst()(bus.handle)
        bus.respond(2)
        assertIdle([false, false], .undetermined)
        request()
        bus.losses.values.first?()
        assertIdle([false, false, false], .undetermined)
        bus.replies.removeFirst()(bus.handle)
        assertIdle([false, false, false], .undetermined)
    }

    func testSimultaneousRequestsShareOneDialog() {
        request()
        request()
        bus.replies.removeFirst()(bus.handle)
        request()
        XCTAssertEqual(bus.tokens.count, 1)
        bus.respond(0)
        assertIdle([true, true, true], .granted)
    }

    func testTheAnswerMayComeBeforeTheReplyOrOnAnotherHandle() {
        request()
        bus.respond(1)
        bus.replies.removeFirst()(bus.handle)
        assertIdle([false], .denied)
        request()
        bus.replies.removeFirst()("/other/handle")
        bus.respond(0)
        XCTAssertEqual(answers, [false])
        bus.respond(0, handle: "/other/handle")
        assertIdle([false, true], .granted)
    }

    func testAnAnswerMayAskAgain() {
        permissions.request(.video) { [unowned self] granted in
            self.answers.append(granted)
            self.request()
        }
        bus.respond(1)
        XCTAssertEqual(bus.tokens.count, 2)
        bus.respond(0)
        assertIdle([false, true], .granted)
    }

    func testTheMicrophoneNeedsNoDialogHere() {
        XCTAssertEqual(permissions.status(of: .audio), .granted)
        permissions.request(.audio) { [unowned self] in self.answers.append($0) }
        XCTAssertEqual(bus.tokens, [])
        assertIdle([true], .undetermined)
    }
}
