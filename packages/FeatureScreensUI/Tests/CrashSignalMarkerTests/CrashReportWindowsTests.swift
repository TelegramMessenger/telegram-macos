#if os(Windows)
import Foundation
import XCTest

extension CrashSignalMarkerTests {
    private func checkStack(_ report: CrashReport, _ places: [String: Int], from first: String, message: String, line: UInt = #line) throws {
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
                XCTAssertEqual([report.procPath, report.exception.signal, report.exception.type, report.exception.codes], [Self.reportedPath, signal, type, codes], message)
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
}
#endif
