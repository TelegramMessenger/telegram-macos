#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class LinuxEndSignalsTests: XCTestCase {
    override func tearDown() { LinuxEndSignals.all.forEach { signal($0, SIG_DFL) } }

    private func signals(_ name: String) throws -> [Bool] {
        let mask = try XCTUnwrap(LinuxEndSignals.signalMask(name))
        return LinuxEndSignals.all.map { mask >> UInt64($0 - 1) & 1 == 1 }
    }

    private func verifyQuit(raising number: Int32? = nil, ignored: Bool = false) throws {
        if ignored { signal(SIGHUP, SIG_IGN) }
        let host = LinuxApplicationTests.Host(), app = LinuxApplication(host: host)
        host.loop = { host, _ in
            XCTAssertEqual(try? self.signals("SigCgt"), [true, !ignored, true])
            guard let number else { return }
            raise(number)
            XCTAssertEqual(try? self.signals("SigCgt"), [false, false, false])
            XCTAssertEqual(host.quits, 0)
            for _ in 0 ..< 100 where host.quits == 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        app.run()
        if ignored { XCTAssertEqual(try signals("SigIgn"), [false, true, false]) }
        if let number {
            XCTAssertEqual(host.quits, 1, "\(number)")
            XCTAssertTrue(app.isTerminating)
        }
    }

    func testEverySignalQuitsTheAppOnceAndTheNextOneIsNoLongerCaught() throws {
        for number in LinuxEndSignals.all { try verifyQuit(raising: number) }
    }

    func testASignalThatTheStartIgnoresStaysIgnored() throws {
        try verifyQuit(ignored: true)
    }

    func testASignalThatTheStartIgnoresIsStillIgnoredAfterTheFirstSignalHasQuitTheApp() throws {
        try verifyQuit(raising: SIGTERM, ignored: true)
    }

    func testBeforeItRunsTheAppCatchesNothing() throws {
        _ = LinuxApplication(host: LinuxApplicationTests.Host())
        XCTAssertEqual(try signals("SigCgt"), [false, false, false])
    }

    func testWakeupPipeSetsCloseOnExec() throws {
        let reader = try XCTUnwrap(LinuxEndSignals.reader)
        let pipe = try FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(reader.output)")
        for entry in try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd") {
            guard let fd = Int32(entry), (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(fd)")) == pipe else { continue }
            XCTAssertNotEqual(fcntl(fd, F_GETFD) & FD_CLOEXEC, 0)
        }
    }
}
#endif
