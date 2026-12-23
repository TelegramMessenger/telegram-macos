import PlatformServices
import PlatformWindows
import XCTest

final class WindowsCapturePermissionsTests: XCTestCase {
    private final class FakeHost: WindowsCaptureHost {
        var access: [PlatformCaptureDevice: Int32] = [:]
        var questions: [(device: PlatformCaptureDevice, reply: (Int32?) -> Void)] = []

        func access(to device: PlatformCaptureDevice) -> Int32? { access[device] }
        func requestAccess(to device: PlatformCaptureDevice, reply: @escaping (Int32?) -> Void) { questions.append((device, reply)) }
    }

    private let host = FakeHost()
    private var delivered: [() -> Void] = []
    private var answers: [String] = []
    private lazy var permissions = WindowsCapturePermissions(host: host, deliver: { [unowned self] in self.delivered.append($0) })

    private func set(_ access: WindowsCapabilityAccess, for device: PlatformCaptureDevice = .video) { host.access[device] = access.rawValue }

    private func ask(_ device: PlatformCaptureDevice = .video, as name: String = "") {
        permissions.request(device) { [unowned self] in self.answers.append("\(name)\($0)") }
    }

    private func deliver() {
        let work = delivered
        delivered = []
        work.forEach { $0() }
    }

    func testEveryWindowsAnswerHasOneMeaning() {
        let meanings: [(Int32?, PlatformPermissionStatus)] = [(0, .denied), (1, .denied), (2, .denied), (3, .undetermined), (4, .granted), (5, .denied), (-1, .denied), (nil, .granted)]
        for (value, expected) in meanings {
            host.access[.audio] = value
            XCTAssertEqual(permissions.status(of: .audio), expected, "\(String(describing: value))")
        }
    }

    func testTheDevicesAreIndependentAndChangesInSettingsCountAtOnce() {
        set(.allowed, for: .audio)
        set(.deniedByUser, for: .video)
        XCTAssertEqual(permissions.status(of: .audio), .granted)
        XCTAssertEqual(permissions.status(of: .video), .denied)
        set(.allowed, for: .video)
        XCTAssertEqual(permissions.status(of: .video), .granted)
    }

    func testAKnownAnswerNeedsNoQuestion() {
        set(.allowed, for: .audio)
        set(.deniedBySystem, for: .video)
        ask(.audio, as: "audio ")
        ask(.video, as: "video ")
        XCTAssertEqual(answers, [])
        deliver()
        XCTAssertEqual(answers, ["audio true", "video false"])
        XCTAssertTrue(host.questions.isEmpty)
    }

    func testRequestsForOneDeviceShareTheQuestion() {
        set(.userPromptRequired, for: .audio)
        set(.userPromptRequired, for: .video)
        ask(.video, as: "first ")
        ask(.audio, as: "audio ")
        ask(.video, as: "second ")
        XCTAssertEqual(host.questions.map(\.device), [.video, .audio])
        host.questions[0].reply(WindowsCapabilityAccess.allowed.rawValue)
        deliver()
        XCTAssertEqual(answers, ["first true", "second true"])
        host.questions[1].reply(WindowsCapabilityAccess.deniedByUser.rawValue)
        deliver()
        XCTAssertEqual(answers, ["first true", "second true", "audio false"])
    }

    func testARepeatedReplyIsIgnored() {
        set(.userPromptRequired)
        ask()
        host.questions[0].reply(WindowsCapabilityAccess.deniedByUser.rawValue)
        host.questions[0].reply(WindowsCapabilityAccess.allowed.rawValue)
        deliver()
        XCTAssertEqual(answers, ["false"])
    }

    func testAnUnansweredQuestionRefusesAndCanBeAskedAgain() {
        set(.userPromptRequired)
        ask()
        host.questions[0].reply(WindowsCapabilityAccess.userPromptRequired.rawValue)
        deliver()
        XCTAssertEqual(answers, ["false"])
        ask()
        XCTAssertEqual(host.questions.count, 2)
        host.questions[1].reply(WindowsCapabilityAccess.allowed.rawValue)
        deliver()
        XCTAssertEqual(answers, ["false", "true"])
    }

    func testAReplyDuringTheQuestionIsDelivered() {
        final class Eager: WindowsCaptureHost {
            func access(to device: PlatformCaptureDevice) -> Int32? { WindowsCapabilityAccess.userPromptRequired.rawValue }
            func requestAccess(to device: PlatformCaptureDevice, reply: @escaping (Int32?) -> Void) { reply(WindowsCapabilityAccess.allowed.rawValue) }
        }
        let answered = expectation(description: "answered")
        WindowsCapturePermissions(host: Eager()).request(.audio) {
            XCTAssertTrue($0)
            XCTAssertTrue(Thread.isMainThread)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
    }
}
