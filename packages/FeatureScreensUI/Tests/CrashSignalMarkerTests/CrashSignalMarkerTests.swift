import Foundation
import XCTest

final class CrashSignalMarkerTests: XCTestCase {
    struct Ending: Equatable { let reason: Process.TerminationReason, status: Int32, said: String }

    private(set) var folder: URL!
    private var marker: URL { folder.appendingPathComponent("crashhandler-signal") }

    override func setUpWithError() throws { try use(folder: "") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func use(folder name: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CrashSignalMarkerTests-" + UUID().uuidString + name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func rename(folder name: String) throws {
        try FileManager.default.removeItem(at: folder)
        try use(folder: name)
    }

    func crash(_ kind: String, threads: Int = 0, _ mode: String = "arm", report: String = "", beginning: String = "") throws -> (ending: Ending, marker: String?) {
        try? FileManager.default.removeItem(at: marker)
        let process = Process(), output = Pipe(), ended = DispatchSemaphore(value: 0)
        #if os(Windows)
        let name = "CrashSignalMarkerChild.exe"
        #else
        let name = "CrashSignalMarkerChild"
        #endif
        #if os(macOS)
        let tests = Bundle(for: Self.self).bundleURL
        #else
        let tests = URL(fileURLWithPath: CommandLine.arguments[0])
        #endif
        process.executableURL = tests.deletingLastPathComponent().appendingPathComponent(name)
        process.arguments = [marker.path, kind, "mtproto-\n1", "org.telegram.\u{f8}", String(threads), mode, report, beginning]
        process.environment = ProcessInfo.processInfo.environment.merging(["SWIFT_BACKTRACE": "enable=no"]) { $1 }
        process.standardOutput = output
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        if ended.wait(timeout: .now() + 15) == .timedOut {
            process.terminate()
            XCTFail("\(kind) \(threads) \(mode) did not end")
            return (Ending(reason: .exit, status: 0, said: ""), nil)
        }
        try? output.fileHandleForWriting.close()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (Ending(reason: process.terminationReason, status: process.terminationStatus, said: said), try? String(contentsOf: marker, encoding: .utf8))
    }

    func check(_ marker: String?, signal: Int32, _ rest: String = "bundle 28?3288\nqueue org.telegram.??\nthread mtproto-?1\n", message: String = "", line: UInt = #line) {
        XCTAssertTrue((0...2).contains { marker == "\(signal) \($0)\n" + rest }, "\(message) \(marker ?? "no marker")", line: line)
    }

    #if os(Windows)
    let abortSignal: Int32 = 22, trapSignal: Int32 = 4, breakpointSignal: Int32 = 5
    #elseif arch(arm64)
    private let abortSignal: Int32 = 6, trapSignal: Int32 = 5, breakpointSignal: Int32 = 5
    #else
    private let abortSignal: Int32 = 6, trapSignal: Int32 = 4, breakpointSignal: Int32 = 4
    #endif

    func testEveryCrashIsRecordedAndEndsTheProcessTheSameWay() throws {
        for (kind, signal) in [("null", Int32(11)), ("abort", abortSignal), ("trap", trapSignal), ("breakpoint", breakpointSignal), ("overflow", 11)] {
            for threads in [0, 1] {
                #if !os(Windows)
                if kind == "overflow", threads == 1 { continue }
                #endif
                let plain = try crash(kind, threads: threads, "plain"), armed = try crash(kind, threads: threads)
                XCTAssertNil(plain.marker)
                XCTAssertEqual(plain.ending.reason, .uncaughtSignal)
                XCTAssertEqual(armed.ending, plain.ending, "\(kind) \(threads)")
                check(armed.marker, signal: signal, message: "\(kind) \(threads)")
            }
        }
    }

    func testTheEarlierHandlerStillRuns() throws {
        for (kind, signal) in [("null", Int32(11)), ("trap", trapSignal), ("abort", abortSignal)] {
            #if !os(Windows)
            if kind == "abort" { continue }
            #endif
            let plain = try crash(kind, "previous"), armed = try crash(kind, "arm previous")
            XCTAssertEqual(plain.ending.said, "previous")
            XCTAssertEqual(armed.ending, plain.ending, kind)
            check(armed.marker, signal: signal, message: kind)
        }
    }

    func testCrashesOnSeveralThreadsLeaveOneWholeMarker() throws {
        for (kind, signal) in [("null", Int32(11)), ("abort", abortSignal)] {
            for _ in 0..<8 { check(try crash(kind, threads: 4).marker, signal: signal, message: kind) }
        }
    }

    func testOnlyAnArmedMarkerIsWritten() throws {
        for kind in ["null", "abort"] {
            let plain = try crash(kind, "plain"), disarmed = try crash(kind, "arm disarmed")
            XCTAssertNil(disarmed.marker)
            XCTAssertEqual(disarmed.ending, plain.ending)
            XCTAssertNotNil(try crash(kind, "arm disarmed again").marker)
        }
    }

    func testADamagedQueueKeepsTheRestOfTheMarker() throws {
        let plain = try crash("queue", "plain"), armed = try crash("queue")
        XCTAssertEqual(armed.ending, plain.ending)
        #if os(Windows)
        check(armed.marker, signal: 11, "bundle 28?3288\nqueue \nthread mtproto-?1\n")
        #else
        check(armed.marker, signal: 11, "bundle 28?3288\n")
        #endif
    }

    func testTheMarkerIsWrittenWhileAnotherThreadHoldsTheHeap() throws {
        try rename(folder: String(repeating: "a", count: 100))
        let plain = try crash("heap", "plain"), armed = try crash("heap")
        XCTAssertEqual(armed.ending, plain.ending)
        check(armed.marker, signal: 11)
    }

    func testTheFolderMayHaveAnyName() throws {
        try rename(folder: " \u{43f}\u{430}\u{43f}\u{43a}\u{430} \u{e9}")
        check(try crash("null").marker, signal: 11)
    }

    #if os(Windows)
    func testAWrongCallThatAnEarlierHandlerAllowsIsNoCrash() throws {
        let plain = try crash("invalid", "previous"), armed = try crash("invalid", "arm previous")
        XCTAssertEqual(plain.ending.said, "previousprevious")
        XCTAssertEqual(armed.ending, plain.ending)
        check(armed.marker, signal: 11)
    }

    func testAFastFailEndsTheProcessWithoutAMarker() throws {
        let plain = try crash("fastfail", "plain"), armed = try crash("fastfail")
        XCTAssertNil(armed.marker)
        XCTAssertEqual(armed.ending, plain.ending)
        XCTAssertEqual(armed.ending.status, 0x409)
    }
    #endif
}
