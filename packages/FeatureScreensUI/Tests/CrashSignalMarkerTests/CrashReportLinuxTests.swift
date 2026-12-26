#if os(Linux)
import Foundation
import XCTest

private struct Program {
    let functions: [(name: String, range: Range<Int>)], buildID: String

    init(_ file: URL) throws {
        let bytes = [UInt8](try Data(contentsOf: file))
        func number(_ offset: Int, _ size: Int) -> Int { bytes[offset ..< offset + size].reversed().reduce(0) { $0 << 8 | Int($1) } }
        func text(_ offset: Int) -> String { String(decoding: bytes[offset...].prefix { $0 != 0 }, as: UTF8.self) }
        let sections = (0 ..< number(0x3c, 2)).map { index in
            let header = number(0x28, 8) + index * number(0x3a, 2)
            return (kind: number(header + 4, 4), start: number(header + 0x18, 8), size: number(header + 0x20, 8), link: number(header + 0x28, 4))
        }
        functions = sections.filter { $0.kind == 2 }.flatMap { table in
            stride(from: table.start, to: table.start + table.size, by: 24).filter { bytes[$0 + 4] & 15 == 2 }.map { entry in
                (text(sections[table.link].start + number(entry, 4)), number(entry + 8, 8) ..< number(entry + 8, 8) + number(entry + 16, 8))
            }
        }
        let note = sections.first { $0.kind == 7 && number($0.start + 8, 4) == 3 && text($0.start + 12) == "GNU" }
        buildID = note.map { note in bytes[note.start + 16 ..< note.start + 16 + number(note.start + 4, 4)].map { String(format: "%02x", $0) }.joined() } ?? ""
    }

    func function(at offset: Int) -> String? { functions.first { $0.range.contains(offset) }?.name }
}

extension CrashSignalMarkerTests {
    private static let ownName = "CrashSignalMarkerChild"
    private var child: URL { URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent(Self.ownName) }

    private func functions(_ thread: Thread, _ report: CrashReport, _ program: Program) -> [String?] {
        thread.frames.enumerated().map { index, frame in
            let place = report.place(frame)
            return place.image == Self.ownName ? program.function(at: place.offset - (index == 0 ? 0 : 1)) : place.image
        }
    }

    func testEveryCrashLeavesAReportWithItsStack() throws {
        let program = try Program(child), signals = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 11: "SIGSEGV"], badWrite = "0x0000000000000001, 0x0000000000000010"
        for (kind, codes, top) in [
            ("null", badWrite, "crash"), ("trap", "", "crash"), ("breakpoint", "", "crash"), ("leaf", badWrite, "libc.so.6"), ("jump", "0x0000000000000008, 0x0000000000000010", nil),
            ("abort", "", "libc.so.6"), ("sent", "", "libc.so.6"), ("malloc", "", "libc.so.6"), ("loader", badWrite, "crash"), ("sandbox", badWrite, "crash"), ("queue", badWrite, "crash"), ("queue abort", "", "libc.so.6"), ("overflow", nil, "overflow"),
        ] as [(String, String?, String?)] {
            for threads in kind == "overflow" ? [0] : [0, 1] {
                let message = "\(kind) \(threads)", plain = try crash(kind, threads: threads, "plain"), crashed = try reported(kind, threads: threads)
                XCTAssertEqual(crashed.ending, plain.ending, message)
                XCTAssertNotNil(crashed.marker, message)
                let report = try XCTUnwrap(crashed.report, message), thread = report.threads[report.faultingThread], stack = functions(thread, report, program)
                XCTAssertEqual([report.procPath, report.exception.signal], [Self.reportedPath, signals[Int(plain.ending.status)]], message)
                XCTAssertTrue(codes == nil || codes == report.exception.codes, "\(message) \(report.exception.codes)")
                XCTAssertEqual(thread.triggered, true)
                XCTAssertEqual([thread.name, thread.queue], ["mtproto-?1", kind.hasPrefix("queue") ? "" : "org.telegram.??"], message)
                XCTAssertEqual(stack.first, top, "\(message) \(stack)")
                if kind == "overflow" {
                    XCTAssertEqual(stack, Array(repeating: "overflow", count: 256))
                } else {
                    let own = stack.filter { ["crash", "threadMain", "crashThisProcess", "main"].contains($0) }
                    XCTAssertEqual(own, threads == 0 ? ["crash", "crashThisProcess", "main"] : ["crash", "threadMain"], "\(message) \(stack)")
                    XCTAssertEqual(stack.last, threads == 0 ? "_start" : "libc.so.6", "\(message) \(stack)")
                }
                XCTAssertTrue(report.threads.flatMap(\.frames).allSatisfy { $0.imageOffset == 0 || report.usedImages[$0.imageIndex].source == "P" }, message)
                XCTAssertEqual(Set(report.threads.map(\.id)).count, report.threads.count)
                XCTAssertEqual(report.threads.count, 1 + threads + (kind == "loader" ? 1 : 0), message)
                XCTAssertTrue(report.threads.dropFirst().allSatisfy { !$0.frames.isEmpty && $0.triggered == nil && $0.queue == nil }, message)
                if threads == 1 { XCTAssertTrue(report.threads.dropFirst().contains { functions($0, report, program).last == "_start" }, message) }
            }
        }
    }

    func testAReportNamesTheLoadedImagesByTheirBuildID() throws {
        let report = try XCTUnwrap(reported("null").report), program = try Program(child)
        let maps = try String(contentsOfFile: "/proc/self/maps", encoding: .utf8), library = try XCTUnwrap(maps.split(whereSeparator: \.isWhitespace).first { $0.hasSuffix("/libc.so.6") })
        for (name, file) in [(Self.ownName, program), ("libc.so.6", try Program(URL(fileURLWithPath: String(library))))] {
            let image = try XCTUnwrap(report.usedImages.first { $0.name == name })
            XCTAssertEqual(image.buildID, file.buildID)
            XCTAssertEqual(image.uuid.replacingOccurrences(of: "-", with: ""), String(file.buildID.prefix(32)).padding(toLength: 32, withPad: "0", startingAt: 0))
            XCTAssertNotNil(UUID(uuidString: image.uuid))
        }
        XCTAssertFalse(program.buildID.isEmpty)
        XCTAssertEqual(report.usedImages.last?.source, "A")
        XCTAssertEqual(Set(report.usedImages.map(\.base)).count, report.usedImages.count)
        XCTAssertFalse(report.usedImages.contains { $0.name?.contains("/") == true })
        for frame in report.threads.flatMap(\.frames) where report.usedImages[frame.imageIndex].source == "P" { XCTAssertLessThan(frame.imageOffset, report.usedImages[frame.imageIndex].size) }
    }

    func testAReportHasTheTimeOfTheCrash() throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        let start = Date(timeIntervalSinceNow: -1), report = try XCTUnwrap(reported("null").report), time = try XCTUnwrap(formatter.date(from: report.captureTime), report.captureTime)
        XCTAssertTrue((start ... Date(timeIntervalSinceNow: 1)).contains(time), report.captureTime)
    }

    func testCrashesOnSeveralThreadsLeaveOneWholeReport() throws {
        let program = try Program(child)
        for kind in ["null", "abort"] {
            for _ in 0 ..< 8 {
                let report = try XCTUnwrap(reported(kind, threads: 4).report, kind)
                XCTAssertEqual(report.threads.filter { $0.triggered == true }.count, 1)
                for thread in report.threads where !thread.frames.isEmpty {
                    let stack = functions(thread, report, program)
                    XCTAssertEqual(stack.last, stack.contains("main") ? "_start" : "libc.so.6", "\(kind) \(stack)")
                }
            }
        }
    }

    func testAStackGoesOnBelowASignalHandler() throws {
        let program = try Program(child), report = try XCTUnwrap(reported("handler").report), thread = try XCTUnwrap(report.threads.last), stack = functions(thread, report, program)
        XCTAssertEqual(report.threads.count, 2)
        XCTAssertEqual(stack.filter { !["libc.so.6", "[vdso]", "announceAndPause"].contains($0) }, ["pauseInHandler", "interruptItself"], "\(stack)")
    }

    func testAStackEndsAtTheFirstAddressOutsideOfTheImages() throws {
        let plain = try crash("outside", "plain"), crashed = try reported("outside"), report = try XCTUnwrap(crashed.report)
        XCTAssertEqual(crashed.ending, plain.ending)
        XCTAssertEqual(report.threads[0].frames.map { report.usedImages[$0.imageIndex].source }, ["A"])
        _ = try crash("outside", report: reportFile.path, beginning: "{}\n{\"procPath\":\"\"")
        let text = try String(contentsOf: reportFile, encoding: .utf8), planted = 0x5061_7474_6572_6e21
        XCTAssertFalse([String(planted), String(planted, radix: 16), "Pattern!", "!nrettaP"].contains { text.contains($0) }, text)
    }

    func testASentSignalEndsTheProcessAlsoAfterAnEarlierHandlerThatReturns() throws {
        XCTAssertEqual(try crash("sent", "returning").ending, Ending(reason: .exit, status: 7, said: "returned"))
        let crashed = try reported("sent", "arm returning")
        XCTAssertEqual(crashed.ending, Ending(reason: .uncaughtSignal, status: 11, said: "returned"))
        XCTAssertNotNil(crashed.report)
        check(crashed.marker, signal: 11)
    }

    func testAWorkerOfDispatchIsInTheReportWithItsStack() throws {
        let program = try Program(child), report = try XCTUnwrap(reported("worker").report), stacks = report.threads.dropFirst().map { functions($0, report, program) }
        XCTAssertTrue(stacks.contains { $0.contains("pauseOnQueue") && $0.contains("libdispatch.so") }, "\(stacks)")
    }

    func testAThreadThatBlocksEverySignalHasNoFrames() throws {
        let plain = try crash("blocked", "plain"), crashed = try reported("blocked"), report = try XCTUnwrap(crashed.report)
        XCTAssertEqual(crashed.ending, plain.ending)
        XCTAssertEqual(report.threads.dropFirst().map(\.name), ["blocked"])
        XCTAssertEqual(report.threads.map(\.frames.isEmpty), [false, true])
    }

    func testACrashOfTheWriterKeepsTheFirstReport() throws {
        let plain = try crash("null", "plain")
        for round in 0 ..< 20 {
            let crashed = try reported("interrupted")
            XCTAssertEqual(crashed.ending, plain.ending, "\(round)")
            check(crashed.marker, signal: 11, message: "\(round)")
            XCTAssertEqual(crashed.report?.threads.first?.triggered, true, "\(round)")
        }
    }

    func testOnlyTheUserCanReadAReport() throws {
        _ = try crash("null", report: reportFile.path, beginning: "{}\n{\"procPath\":\"\"")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: reportFile.path)[.posixPermissions] as? Int, 0o600)
    }
}
#endif
