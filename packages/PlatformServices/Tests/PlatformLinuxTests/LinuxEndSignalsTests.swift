#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class LinuxEndSignalsTests: XCTestCase {
    override func tearDown() { LinuxEndSignals.all.forEach { signal($0, SIG_DFL) } }

    private func signals(_ name: String) throws -> [Bool] {
        let status = try String(contentsOfFile: "/proc/self/status", encoding: .utf8), line = try XCTUnwrap(status.split(separator: "\n").first { $0.hasPrefix(name + ":") })
        let mask = try XCTUnwrap(UInt64(line.split(whereSeparator: \.isWhitespace)[1], radix: 16))
        return LinuxEndSignals.all.map { mask >> UInt64($0 - 1) & 1 == 1 }
    }

    func testEverySignalQuitsTheAppOnceAndTheNextOneIsNoLongerCaught() throws {
        for number in LinuxEndSignals.all {
            let host = LinuxApplicationTests.Host(), app = LinuxApplication(host: host)
            host.loop = { host, _ in
                XCTAssertEqual(try? self.signals("SigCgt"), [true, true, true])
                raise(number)
                XCTAssertEqual(try? self.signals("SigCgt"), [false, false, false])
                XCTAssertEqual(host.quits, 0)
                for _ in 0 ..< 100 where host.quits == 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            }
            app.run()
            XCTAssertEqual(host.quits, 1, "\(number)")
            XCTAssertTrue(app.isTerminating)
        }
    }

    func testASignalThatTheStartIgnoresStaysIgnored() throws {
        signal(SIGHUP, SIG_IGN)
        let app = LinuxApplication(host: LinuxApplicationTests.Host())
        app.run()
        XCTAssertEqual(try signals("SigIgn"), [false, true, false])
        XCTAssertEqual(try signals("SigCgt"), [true, false, true])
    }

    func testASignalThatTheStartIgnoresIsStillIgnoredAfterTheFirstSignalHasQuitTheApp() throws {
        signal(SIGHUP, SIG_IGN)
        let host = LinuxApplicationTests.Host(), app = LinuxApplication(host: host)
        host.loop = { host, _ in
            raise(SIGTERM)
            XCTAssertEqual(try? self.signals("SigIgn"), [false, true, false])
            XCTAssertEqual(try? self.signals("SigCgt"), [false, false, false])
            for _ in 0 ..< 100 where host.quits == 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        app.run()
        XCTAssertEqual(host.quits, 1)
    }

    func testBeforeItRunsTheAppCatchesNothing() throws {
        _ = LinuxApplication(host: LinuxApplicationTests.Host())
        XCTAssertEqual(try signals("SigCgt"), [false, false, false])
    }
}
#endif
