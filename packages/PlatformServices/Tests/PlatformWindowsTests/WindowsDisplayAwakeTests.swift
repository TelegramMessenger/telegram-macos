import PlatformServices
import PlatformWindows
import XCTest

final class WindowsDisplayAwakeTests: XCTestCase {
    private final class FakeRequest: WindowsPowerRequest {
        let reason: String
        let refused: WindowsPowerRequestKind?
        var held: [WindowsPowerRequestKind] = []
        var log: [String] = []

        init(reason: String, refused: WindowsPowerRequestKind?) {
            self.reason = reason
            self.refused = refused
        }

        func set(_ kind: WindowsPowerRequestKind) -> Bool {
            log.append("set \(kind)")
            guard kind != refused else { return false }
            held.append(kind)
            return true
        }
        func clear(_ kind: WindowsPowerRequestKind) {
            log.append("clear \(kind)")
            held.removeAll { $0 == kind }
        }
        func close() { log.append("close") }
    }

    private var made: [FakeRequest] = []
    private var refused: WindowsPowerRequestKind?
    private var isAvailable = true
    private lazy var awake = WindowsDisplayAwake { [unowned self] reason in
        guard self.isAvailable else { return nil }
        self.made.append(FakeRequest(reason: reason, refused: self.refused))
        return self.made.last
    }

    func testARequestKeepsTheSystemAndTheDisplayUntilItIsCancelled() throws {
        let request = try XCTUnwrap(awake.request(reason: "Video Playing"))
        XCTAssertEqual(made.map(\.reason), ["Video Playing"])
        XCTAssertEqual(made[0].log, ["set system", "set display"])
        request.cancel()
        request.cancel()
        XCTAssertEqual(made[0].log, ["set system", "set display", "clear display", "clear system", "close"])
    }

    func testReleasingTheRequestClearsIt() {
        var request = awake.request(reason: "Group Call")
        XCTAssertNotNil(request)
        request = nil
        XCTAssertEqual(made[0].held, [])
        XCTAssertEqual(made[0].log.last, "close")
    }

    func testRequestsAreIndependent() throws {
        let video = try XCTUnwrap(awake.request(reason: "Video Playing"))
        let call = try XCTUnwrap(awake.request(reason: "Group Call"))
        video.cancel()
        XCTAssertEqual(made.map(\.held), [[], [.system, .display]])
        call.cancel()
        XCTAssertEqual(made.map(\.held), [[], []])
    }

    func testARefusalUndoesWhatWasSetAndTheNextAttemptAsksAgain() {
        refused = .display
        XCTAssertNil(awake.request(reason: "Video Playing"))
        XCTAssertEqual(made[0].log, ["set system", "set display", "clear system", "close"])
        refused = .system
        XCTAssertNil(awake.request(reason: "Video Playing"))
        XCTAssertEqual(made[1].log, ["set system", "close"])
        isAvailable = false
        XCTAssertNil(awake.request(reason: "Video Playing"))
        (refused, isAvailable) = (nil, true)
        let request = awake.request(reason: "Video Playing")
        XCTAssertNotNil(request)
        XCTAssertEqual(made[2].held, [.system, .display])
    }

    func testTheApplicationHoldsTheDisplay() throws {
        let app = WindowsApplication(host: WindowsApplicationTests.Host(), displayAwake: awake)
        let request = try XCTUnwrap(app.keepDisplayAwake(reason: "Video Playing"))
        XCTAssertEqual(made[0].held, [.system, .display])
        request.cancel()
        XCTAssertEqual(made[0].held, [])
        XCTAssertNil(WindowsApplication(host: WindowsApplicationTests.Host(), displayAwake: nil).keepDisplayAwake(reason: "Video Playing"))
    }
}
