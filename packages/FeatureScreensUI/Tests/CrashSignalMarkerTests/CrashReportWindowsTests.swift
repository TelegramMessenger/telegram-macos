#if os(Windows)
import Foundation
import XCTest

extension CrashSignalMarkerTests {
    private struct Frame: Decodable { let imageIndex, imageOffset: Int }
    private struct Thread: Decodable { let id: Int, name, queue: String?, triggered: Bool?, frames: [Frame] }
    private struct Image: Decodable { let source: String, name: String?, uuid: String, base, size: Int, age: Int? }
    private struct Exception: Decodable { let signal, type, codes: String }
    private struct Report: Decodable {
        let procPath, captureTime: String, exception: Exception, faultingThread: Int, threads: [Thread], usedImages: [Image]

        func place(_ frame: Frame) -> (image: String?, offset: Int) { (usedImages[frame.imageIndex].name, frame.imageOffset) }
    }

    private static let header = #"{"bug_type":"309"}"#, path = "C:\\Папка \"é\"\\Telegram.exe"
    private var reportFile: URL { folder.appendingPathComponent("Telegram.exe-отчёт.ips") }

    private func reported(_ kind: String, threads: Int = 0, _ mode: String = "arm") throws -> (ending: Ending, marker: String?, report: Report?, places: [String: Int]) {
        let body = String(decoding: try JSONEncoder().encode(["procPath": Self.path]).dropLast(), as: UTF8.self)
        let crash = try crash(kind, threads: threads, mode, report: reportFile.path, beginning: Self.header + "\n" + body)
        let places = crash.ending.said.split(separator: "\n").map { $0.split(separator: " ") }.filter { $0.count == 2 }
        var report: Report?
        if let data = try? Data(contentsOf: reportFile) {
            let parts = data.split(separator: UInt8(ascii: "\n"), maxSplits: 1)
            XCTAssertEqual(String(decoding: parts[0], as: UTF8.self), Self.header)
            report = try JSONDecoder().decode(Report.self, from: parts[1])
            try FileManager.default.removeItem(at: reportFile)
        }
        return (crash.ending, crash.marker, report, Dictionary(uniqueKeysWithValues: places.map { (String($0[0]), Int($0[1]) ?? 0) }))
    }

    private func checkStack(_ report: Report, _ places: [String: Int], from first: String, message: String, line: UInt = #line) throws {
        let own = "CrashSignalMarkerChild.exe", stack = report.threads[0].frames.map(report.place)
        let starts = places.values.sorted() + [Int.max]
        func name(_ place: (image: String?, offset: Int)) -> String? {
            guard place.image == own else { return nil }
            return places.first { start in start.value <= place.offset && place.offset < start.value + 0x400 && !starts.contains { $0 > start.value && $0 <= place.offset } }?.key
        }
        let names = stack.compactMap(name)
        XCTAssertEqual(names.first, first, "\(message) \(stack)", line: line)
        XCTAssertTrue(names.contains("runCrash") || first == "overflow" && stack.count == 256, "\(message) \(stack)", line: line)
    }

    func testEveryCrashLeavesAReportWithItsStack() throws {
        for (kind, signal, type, codes) in [
            ("null", "SIGSEGV", "0xc0000005", "0x0000000000000001, 0x0000000000000010"), ("trap", "SIGILL", "0xc000001d", ""), ("breakpoint", "SIGTRAP", "0x80000003", ""),
            ("abort", "SIGABRT", "0x00000000", ""), ("overflow", "SIGSEGV", "0xc00000fd", ""), ("heap", "SIGSEGV", "0xc0000005", "0x0000000000000001, 0x0000000000000010"),
            ("damaged", "SIGABRT", "0xc0000374", ""), ("invalid", "SIGABRT", "0xc0000409", ""),
        ] {
            for threads in [0, 1] {
                let message = "\(kind) \(threads)", plain = try crash(kind, threads: threads, "plain"), crashed = try reported(kind, threads: threads)
                XCTAssertEqual(crashed.ending.status, plain.ending.status, message)
                XCTAssertEqual(crashed.ending.reason, plain.ending.reason, message)
                XCTAssertNotNil(crashed.marker, message)
                let report = try XCTUnwrap(crashed.report, message), thread = report.threads[report.faultingThread]
                XCTAssertEqual([report.procPath, report.exception.signal, report.exception.type, report.exception.codes], [Self.path, signal, type, codes], message)
                XCTAssertEqual(thread.triggered, true)
                XCTAssertEqual([thread.name, thread.queue], ["mtproto-?1", "org.telegram.??"], message)
                XCTAssertEqual(Set(report.threads.map(\.id)).count, report.threads.count)
                XCTAssertTrue(report.threads.dropFirst().allSatisfy { !$0.frames.isEmpty && $0.triggered == nil && $0.name != "crash-report" }, message)
                XCTAssertGreaterThanOrEqual(report.threads.count, 1 + threads + (kind == "heap" ? 1 : 0), message)
                try checkStack(report, crashed.places, from: crashed.places[kind] == nil ? "crash" : kind, message: message)
            }
        }
    }

    func testAReportNamesTheLoadedImagesByTheIDOfTheirSymbols() throws {
        let report = try XCTUnwrap(reported("null").report)
        let image = try XCTUnwrap(report.usedImages.first { $0.name?.lowercased() == "ntdll.dll" })
        let library = try Data(contentsOf: URL(fileURLWithPath: "C:/Windows/System32/ntdll.dll")), symbols = try XCTUnwrap(library.range(of: Data("ntdll.pdb\0".utf8)))
        let bytes = Array(library[symbols.lowerBound - 24 ..< symbols.lowerBound]), order = [7, 6, 5, 4, 9, 8, 11, 10] + Array(12 ..< 20)
        XCTAssertEqual(bytes.prefix(4), ArraySlice("RSDS".utf8))
        XCTAssertEqual(image.uuid.replacingOccurrences(of: "-", with: ""), order.map { String(format: "%02x", bytes[$0]) }.joined())
        XCTAssertNotNil(UUID(uuidString: image.uuid))
        XCTAssertEqual(image.age, Int(bytes[20]))
        XCTAssertTrue(report.usedImages.contains { $0.name == "CrashSignalMarkerChild.exe" })
        XCTAssertEqual(report.usedImages.last?.source, "A")
        for frame in report.threads.flatMap(\.frames) where frame.imageIndex < report.usedImages.count - 1 {
            XCTAssertLessThan(frame.imageOffset, report.usedImages[frame.imageIndex].size)
        }
    }

    func testCrashesOnSeveralThreadsLeaveOneWholeReport() throws {
        for kind in ["null", "abort", "tables", "damaged", "invalid"] {
            let reports = try (0 ..< 8).compactMap { _ in try reported(kind, threads: 4).report }
            XCTAssertGreaterThanOrEqual(reports.count, kind == "abort" ? 7 : 8, kind)
            for report in reports {
                XCTAssertEqual(report.threads.filter { $0.triggered == true }.count, 1)
                XCTAssertGreaterThanOrEqual(report.threads.count, 5)
            }
        }
    }

    func testAProcessWhoseOtherThreadsHoldTheUnwindTablesStillEnds() throws {
        let plain = try crash("tables", "plain")
        for round in 0 ..< 50 {
            let start = Date(), crashed = try reported("tables")
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.5, "\(round)")
            XCTAssertEqual(crashed.ending.status, plain.ending.status, "\(round)")
            XCTAssertEqual(crashed.report?.threads.first?.triggered, true, "\(round)")
        }
    }

    func testAReportOfDamagedRegistersHasTheFirstFrame() throws {
        let report = try XCTUnwrap(reported("registers").report)
        XCTAssertEqual(report.exception.type, "0xc0000005")
        XCTAssertEqual(report.threads[0].frames.map(\.imageOffset), [16])
        XCTAssertEqual(report.usedImages[report.threads[0].frames[0].imageIndex].source, "A")
    }

    func testOnlyAnArmedMarkerLeavesAReport() throws {
        for kind in ["null", "abort", "damaged", "invalid"] {
            XCTAssertNil(try reported(kind, "arm disarmed").report)
            XCTAssertNotNil(try reported(kind, "arm disarmed again").report)
        }
    }

    func testAReportThatCannotBeWrittenChangesNothing() throws {
        let plain = try crash("null", "plain"), missing = folder.appendingPathComponent("missing/report.ips").path
        for beginning in ["{", String(repeating: " ", count: 8 << 10)] {
            let crashed = try crash("null", report: missing, beginning: beginning)
            XCTAssertEqual(crashed.ending.status, plain.ending.status)
            XCTAssertEqual(crashed.ending.said.contains("unarmed"), beginning.count > 1)
            check(crashed.marker, signal: 11)
        }
    }
}
#endif
