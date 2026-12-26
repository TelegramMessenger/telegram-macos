#if !os(macOS)
import Foundation
import XCTest

extension CrashSignalMarkerTests {
    struct Frame: Decodable { let imageIndex, imageOffset: Int }
    struct Thread: Decodable { let id: Int, name, queue: String?, triggered: Bool?, frames: [Frame] }
    struct Image: Decodable { let source: String, name, buildID: String?, uuid: String, base, size: Int, age: Int? }
    struct Exception: Decodable { let signal, type, codes: String }
    struct CrashReport: Decodable {
        let procPath, captureTime: String, exception: Exception, faultingThread: Int, threads: [Thread], usedImages: [Image]

        func place(_ frame: Frame) -> (image: String?, offset: Int) { (usedImages[frame.imageIndex].name, frame.imageOffset) }
    }

    static let header = #"{"bug_type":"309"}"#, reportedPath = "C:\\Папка \"é\"\\Telegram.exe"
    var reportFile: URL { folder.appendingPathComponent("Telegram.exe-отчёт.ips") }

    func reported(_ kind: String, threads: Int = 0, _ mode: String = "arm") throws -> (ending: Ending, marker: String?, report: CrashReport?, places: [String: Int]) {
        let body = String(decoding: try JSONEncoder().encode(["procPath": Self.reportedPath]).dropLast(), as: UTF8.self)
        let crash = try crash(kind, threads: threads, mode, report: reportFile.path, beginning: Self.header + "\n" + body)
        let places = crash.ending.said.split(separator: "\n").map { $0.split(separator: " ") }.filter { $0.count == 2 }
        var report: CrashReport?
        if let data = try? Data(contentsOf: reportFile) {
            let parts = data.split(separator: UInt8(ascii: "\n"), maxSplits: 1)
            XCTAssertEqual(String(decoding: parts[0], as: UTF8.self), Self.header)
            report = try JSONDecoder().decode(CrashReport.self, from: parts[1])
            try FileManager.default.removeItem(at: reportFile)
        }
        return (crash.ending, crash.marker, report, Dictionary(uniqueKeysWithValues: places.map { (String($0[0]), Int($0[1]) ?? 0) }))
    }

    func testOnlyAnArmedMarkerLeavesAReport() throws {
        #if os(Windows)
        let kinds = ["null", "abort", "damaged", "invalid"]
        #else
        let kinds = ["null", "abort"]
        #endif
        for kind in kinds {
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
